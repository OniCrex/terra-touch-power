// SPDX-License-Identifier: GPL-2.0-only
/*
 * Wortmann Terra Mobile 360-13 (board TN5-133MC2-YD): touchscreen power fix.
 *
 * The DSDT does not list \_SB.PC00.I2C1.PXTC in a _PR0 of the GXTP7385
 * touchscreen, so Linux regards it as unused and the touchscreen has no power after boot.
 * Switch it on again and let i2c-hid probe the touchscreen.
 */
#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt

#include <linux/acpi.h>
#include <linux/delay.h>
#include <linux/device.h>
#include <linux/dmi.h>
#include <linux/i2c.h>
#include <linux/module.h>
#include <linux/platform_device.h>
#include <linux/pm.h>
#include <linux/suspend.h>
#include <linux/unaligned.h>
#include <linux/workqueue.h>
#include <acpi/button.h>

#define PWR_PATH "\\_SB.PC00.I2C1.PXTC"
#define TS_NAME  "i2c-GXTP7385:00"

/*
 * wCommandRegister from the HID descriptor of the GXTP7385. Do not read the
 * descriptor here: that makes a running controller stop reporting touches.
 */
#define HID_CMD_REG	0x0287

/* Shorter breaks do not reset a controller that was put to sleep. */
#define POWER_OFF_MS	1200

static bool touch_wake = true;
module_param(touch_wake, bool, 0644);
MODULE_PARM_DESC(touch_wake, "Wake from suspend by touch while the lid is open (default: true)");

static struct platform_device *pdev;
static bool kept_awake;

static const struct dmi_system_id ids[] = {
	{ .matches = {
		DMI_MATCH(DMI_SYS_VENDOR, "Wortmann_AG"),
		DMI_MATCH(DMI_BOARD_NAME, "TN5-133MC2-YD"),
	} },
	{ }
};

/* Returns 1 if the power had to be switched on, 0 if it was on already. */
static int power_on(void)
{
	unsigned long long sta = 0;
	acpi_handle h;

	if (ACPI_FAILURE(acpi_get_handle(NULL, PWR_PATH, &h)))
		return -ENODEV;
	if (ACPI_FAILURE(acpi_evaluate_integer(h, "_STA", NULL, &sta)))
		return -EIO;
	if (sta) {
		pr_info("touch power is on\n");
		return 0;
	}
	if (ACPI_FAILURE(acpi_evaluate_object(h, "_ON", NULL, NULL)))
		return -EIO;
	msleep(300);
	if (ACPI_FAILURE(acpi_evaluate_integer(h, "_STA", NULL, &sta)) || !sta) {
		pr_err("could not switch touch power on\n");
		return -EIO;
	}
	pr_info("touch power was off, switched on\n");
	return 1;
}

static bool is_bound(struct device *dev)
{
	bool bound;

	device_lock(dev);
	bound = dev->driver;
	device_unlock(dev);
	return bound;
}

static void power_off(void)
{
	acpi_handle h;

	if (ACPI_SUCCESS(acpi_get_handle(NULL, PWR_PATH, &h)))
		acpi_evaluate_object(h, "_OFF", NULL, NULL);
}

static int fix_touch(void)
{
	struct device *dev;
	int switched, ret;

	switched = power_on();
	if (switched < 0)
		return switched;

	dev = bus_find_device_by_name(&i2c_bus_type, NULL, TS_NAME);
	if (!dev)
		return 0; /* not enumerated yet: i2c-hid will probe it normally */

	/* After a power loss the controller needs a full probe, even if bound. */
	if (!switched && is_bound(dev))
		goto out;

	ret = device_reprobe(dev);
	if (!is_bound(dev)) {
		/* A controller that was put to sleep only returns zeros. */
		pr_info("no answer, power cycling the touchscreen\n");
		power_off();
		msleep(POWER_OFF_MS);
		if (power_on() >= 0)
			ret = device_reprobe(dev);
	}
	if (is_bound(dev))
		pr_info("touchscreen ready\n");
	else
		pr_warn("touchscreen not available: %d\n", ret);
out:
	put_device(dev);
	return 0;
}

/*
 * i2c-hid sends the controller to sleep on suspend, and then it does not
 * report touches any more. Switch it on again so that a touch can wake us.
 *
 * Runs after i2c-hid has suspended, but before the I2C controller does.
 */
static int wake_suspend_late(struct device *unused)
{
	struct device *dev;
	u8 cmd[4];
	int ret;

	/* With a closed lid the panel could wake the laptop in a bag. */
	if (!touch_wake || acpi_lid_open() == 0)
		return 0;

	dev = bus_find_device_by_name(&i2c_bus_type, NULL, TS_NAME);
	if (!dev)
		return 0;
	if (dev->driver && device_may_wakeup(dev)) {
		put_unaligned_le16(HID_CMD_REG, cmd);
		cmd[2] = 0x00; /* power state: on */
		cmd[3] = 0x08; /* opcode: SET_POWER */
		ret = i2c_master_send(to_i2c_client(dev), cmd, sizeof(cmd));
		kept_awake = true;
		if (ret == sizeof(cmd))
			pr_info("touchscreen stays on to wake the laptop\n");
		else
			pr_warn("wake by touch failed: %d\n", ret);
	}
	put_device(dev);
	return 0; /* never block suspend */
}

static const struct dev_pm_ops wake_pm_ops = {
	LATE_SYSTEM_SLEEP_PM_OPS(wake_suspend_late, NULL)
};

static struct platform_driver wake_driver = {
	.driver = {
		.name = KBUILD_MODNAME,
		.pm = pm_sleep_ptr(&wake_pm_ops),
	},
};

/* Optional feature: the touchscreen also works if this fails. */
static void wake_setup(void)
{
	struct i2c_client *client;
	struct device *dev;

	dev = bus_find_device_by_name(&i2c_bus_type, NULL, TS_NAME);
	if (!dev)
		return;
	client = to_i2c_client(dev);

	if (platform_driver_register(&wake_driver))
		goto out;
	pdev = platform_device_register_simple(KBUILD_MODNAME,
					       PLATFORM_DEVID_NONE, NULL, 0);
	if (IS_ERR(pdev))
		goto err_driver;
	/* The link makes sure that we suspend before the I2C controller. */
	if (!device_link_add(&pdev->dev, client->adapter->dev.parent,
			     DL_FLAG_AUTOREMOVE_CONSUMER))
		goto err_device;
	goto out;

err_device:
	platform_device_unregister(pdev);
err_driver:
	platform_driver_unregister(&wake_driver);
	pdev = NULL;
	pr_warn("could not set up wake by touch\n");
out:
	put_device(dev);
}

static void wake_remove(void)
{
	if (!pdev)
		return;
	platform_device_unregister(pdev);
	platform_driver_unregister(&wake_driver);
}

/*
 * A controller that stayed on during suspend does not report touches after
 * resume. Disconnect it and switch it off, fix_touch() then starts it again.
 */
static void reset_touch(void)
{
	struct device *dev;

	dev = bus_find_device_by_name(&i2c_bus_type, NULL, TS_NAME);
	if (!dev)
		return;
	device_release_driver(dev);
	put_device(dev);
	power_off();
	msleep(POWER_OFF_MS);
}

static void resume_work_fn(struct work_struct *work)
{
	if (kept_awake) {
		kept_awake = false;
		reset_touch();
	}
	fix_touch();
}

static DECLARE_WORK(resume_work, resume_work_fn);

static int pm_event(struct notifier_block *nb, unsigned long ev, void *p)
{
	switch (ev) {
	case PM_SUSPEND_PREPARE:
	case PM_HIBERNATION_PREPARE:
		flush_work(&resume_work);
		break;
	case PM_POST_SUSPEND:
	case PM_POST_HIBERNATION:
		/* Takes more than a second, so do not delay the resume. */
		schedule_work(&resume_work);
		break;
	}
	return NOTIFY_DONE;
}

static struct notifier_block pm_nb = { .notifier_call = pm_event };

static int __init terra_init(void)
{
	int ret;

	if (!dmi_check_system(ids))
		return -ENODEV;
	ret = fix_touch();
	if (ret)
		return ret;
	ret = register_pm_notifier(&pm_nb);
	if (ret)
		return ret;
	wake_setup();
	return 0;
}

static void __exit terra_exit(void)
{
	unregister_pm_notifier(&pm_nb);
	cancel_work_sync(&resume_work);
	wake_remove();
}

module_init(terra_init);
module_exit(terra_exit);
MODULE_ALIAS("acpi*:GXTP7385:*");
MODULE_DESCRIPTION("Touchscreen power fix for Wortmann Terra Mobile 360-13");
MODULE_VERSION("1.3");
MODULE_LICENSE("GPL");
