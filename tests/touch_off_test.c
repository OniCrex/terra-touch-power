// SPDX-License-Identifier: GPL-2.0-only
/*
 * Test helper: switches the touchscreen power off, like after a cold start.
 * It never stays loaded: insmod always reports an error, that is intended.
 */
#include <linux/acpi.h>
#include <linux/dmi.h>
#include <linux/module.h>

static const struct dmi_system_id ids[] = {
	{ .matches = {
		DMI_MATCH(DMI_SYS_VENDOR, "Wortmann_AG"),
		DMI_MATCH(DMI_BOARD_NAME, "TN5-133MC2-YD"),
	} },
	{ }
};

static int __init touch_off_init(void)
{
	acpi_handle h;

	if (!dmi_check_system(ids))
		return -ENODEV;
	if (ACPI_FAILURE(acpi_get_handle(NULL, "\\_SB.PC00.I2C1.PXTC", &h)) ||
	    ACPI_FAILURE(acpi_evaluate_object(h, "_OFF", NULL, NULL)))
		return -EIO;
	return -EAGAIN;
}

module_init(touch_off_init);
MODULE_DESCRIPTION("Test helper: switch the Terra 360-13 touchscreen off");
MODULE_LICENSE("GPL");
