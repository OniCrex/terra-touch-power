# Touchscreen fix for the Wortmann Terra Mobile 360-13 on Linux

The touchscreen (Goodix `GXTP7385`) does not work on Linux, although the driver exists. This small kernel module fixes it.

[Deutsche Anleitung](#deutsch)

> [!WARNING]
> **Everything in this repository was made with AI** (Claude by Anthropic): the kernel module, the scripts and this documentation.
>
> The manufacturer does not provide Linux drivers for this laptop, so I had to help myself with AI. The fix works on my own laptop, but no kernel developer has reviewed it. Please treat it with caution: a kernel module runs with full system privileges and can crash the system. Read the code before you install it, back up your data, and use it at your own risk.

## Supported hardware

| | |
|---|---|
| Laptop | Wortmann Terra Mobile 360-13 (1470421 / 1220770) |
| Board | `TN5-133MC2-YD`, BIOS `TN5V3.03` |
| Touchscreen | Goodix `GXTP7385`, I2C HID `27C6:0118` |
| Tested on | Ubuntu 26.04.1, kernel 7.0.0-56-generic, Secure Boot enabled |

The module refuses to load on any other board.

Tested with version 1.3: boot, suspend/resume (s2idle) and wake by touch. Tested with version 1.1: power loss during suspend and a controller that stopped answering. Not tested: suspend with the lid closed, deep sleep (S3), hibernation, other distributions, other BIOS versions.

## Cause

The BIOS (ACPI DSDT) defines a power resource for the touchscreen, `\_SB.PC00.I2C1.PXTC`, but only links it to an inactive device entry (`TPL1`). The real touchscreen (`TPL3`) does not reference it. Linux therefore treats the resource as unused, and the touchscreen has no power after boot. `i2c_hid_acpi` gets no answer and gives up without an error message.

The kernel already has a [quirk for the same kind of BIOS bug](https://lore.kernel.org/linux-acpi/20230420110220.23168-1-hdegoede@redhat.com/T/) on the Toshiba Click Mini.

The module calls the BIOS's own `_ON` method for that resource and then lets the regular driver probe the touchscreen again:

```
terra_touch_power: touch power was off, switched on
terra_touch_power: touchscreen ready
```

After suspend, the module checks the power again and reconnects the touchscreen if it was lost. If the controller does not answer while connecting, the module switches the power off for a moment and tries once more.

## Wake by touch

Linux puts the controller to sleep on suspend, so touching the screen does not wake the laptop. The module switches the controller on again, but only while the lid is open. After waking up it restarts the controller, so the touchscreen needs about two seconds until it works again. This uses slightly more power during suspend. To turn it off permanently:

```bash
echo "options terra_touch_power touch_wake=0" | sudo tee /etc/modprobe.d/terra-touch-power.conf
```

Then reboot.

## Install (Ubuntu)

Check whether your laptop is affected (changes nothing):

```bash
bash check.sh
```

Install:

```bash
sudo bash install.sh
```

With Secure Boot enabled, the script creates a signing key on your machine if there is none yet, and asks for a one-time password. Wait for `DONE`, reboot, and in the blue menu choose **Enroll MOK → Continue → Yes → password → Reboot**. Do not choose "Continue boot", as that discards the request.

Enrolling the key means Secure Boot accepts every module signed with it. The private key stays on your machine, readable by root only. Never publish it.

DKMS rebuilds the module after kernel updates.

## Test

The test program checks whether touches really arrive, not only whether the driver is loaded. Run it in a terminal on the laptop and follow the instructions on the screen:

```bash
sudo bash tests/test.sh all
```

| Test | What it does |
|---|---|
| `touch` | Checks that touches arrive (default) |
| `coldstart` | Switches the touchscreen power off and on three times, like after booting |
| `wake` | Suspends twice, you wake the laptop by touch |
| `suspend` | Suspends once, the laptop wakes up by itself |
| `all` | All of the above, about two minutes |

Save your work first. The laptop suspends several times, and the touchscreen stops working for a moment in between. If the laptop does not wake up, press the power button briefly. `coldstart` builds a small helper module and, with Secure Boot, signs it with the key created by `install.sh`. All settings are restored at the end.

`RESULT: 0 failed` means that everything works. If something fails, please open an issue with the output of the test and of `bash check.sh`.

## Uninstall

```bash
sudo bash uninstall.sh
```

## Deutsch

> [!WARNING]
> **Alles in diesem Repository wurde mit KI erstellt** (Claude von Anthropic): das Kernelmodul, die Skripte und diese Anleitung.
>
> Der Hersteller stellt für diesen Laptop keine Linux-Treiber bereit, deshalb musste ich mir mit KI helfen. Der Fix funktioniert auf meinem eigenen Laptop, wurde aber von keinem Kernel-Entwickler geprüft. Bitte entsprechend vorsichtig behandeln: Ein Kernelmodul läuft mit vollen Systemrechten und kann das System zum Absturz bringen. Lies den Code vor der Installation, sichere deine Daten und nutze ihn auf eigene Gefahr.

Der Touchscreen (Goodix `GXTP7385`) bekommt unter Linux nach dem Booten keinen Strom, weil seine Stromversorgung im BIOS dem falschen Gerät zugeordnet ist. Dieses Kernelmodul schaltet sie ein und verbindet danach den normalen Treiber. Außerdem weckt eine Berührung den Laptop bei offenem Deckel aus dem Standby.

1. Prüfen, ob dein Laptop betroffen ist: `bash check.sh`
2. Installieren: `sudo bash install.sh`
3. Bei aktivem Secure Boot ein Einmal-Passwort festlegen (am besten ohne y und z, da im Menü oft die US-Tastatur gilt) und auf `DONE` warten.
4. Neu starten und im blauen Menü **Enroll MOK → Continue → Yes → Passwort → Reboot** wählen. Nicht „Continue boot“, sonst wird die Anmeldung verworfen.

Testen: `sudo bash tests/test.sh all` und den Anweisungen im Terminal folgen. Vorher offene Arbeiten speichern, denn der Laptop geht mehrmals in den Standby. `RESULT: 0 failed` heißt, dass alles funktioniert. Nur kurz prüfen, ob Berührungen ankommen: `sudo bash tests/test.sh touch`

Entfernen: `sudo bash uninstall.sh`

## License

GPL-2.0-only, see [LICENSE](LICENSE). No warranty; use at your own risk.
