# FocalTech FTE6600 (SPI) fingerprint on Linux — root cause & working recipe

Notes from getting the **FocalTech FTE6600 SPI fingerprint reader working on a One-Netbook
mini laptop** (Ubuntu 26.04, kernel 7.0.0-43). Everything here is reproduced from a real
machine, not inferred.

If you landed here from `Failed to get power GPIO 0: -2` or `init sensor error!`, read
[Root cause](#root-cause-the-driver-asks-for-the-wrong-gpio) first — the usual conclusion
("the ACPI tables don't describe this sensor, the driver is guessing pins, this board is
hopeless") is **wrong**.

> **No proprietary binaries in this repository.** The matching engine (`libfprint` with the
> FocalTech TOD/SPI backend) is closed source. It is *not* included here and must not be
> mirrored: the original `ubuntu_spi` repo was taken down after a DMCA notice for
> redistributing it without source. Only the GPL-2.0 kernel module and documentation live
> here.

安装 / 恢复步骤，以及一份给自动化 agent 用的执行清单（中文，含哈希校验闸门、六个已知坑、回滚与验收点）：
[INSTALL-zh.md](INSTALL-zh.md)

---

## Symptoms

```
focal focal_spi_probe enter
focalfp-spi spi-FTE6600:00: Failed to get power GPIO 0: -2
focalfp-spi spi-FTE6600:00: probe with driver focalfp-spi failed with error -2
```

* no `/dev/focal_moh_spi`
* `fprintd-list` → `No devices available`
* desktop settings shows no fingerprint page
* with other variants of the driver, `fprintd-enroll` fails with
  `Open failed with error: init sensor error!`

## Root cause: the driver asks for the **wrong GPIO**

The sensor is `\_SB.PC00.SPI1.FPRT`, whose `_HID` is a method returning `"FTE6600"`. Its
`_CRS` is `ConcatenateResTemplate(SBFB, SBFG)`:

| resource | pin source | decoded (`GNUM(x) = GINF(group,6) + pad`, `group = (x & 0xFF0000) >> 16`, `pad = x & 0xFFFF`) |
|---|---|---|
| `GpioInt` (interrupt) | `GNUM(0x090E0003)` | group 14 / pad 3 |
| `GpioIo` (output) | `GNUM(0x0900000E)` | **group 0 / pad 14**, `PullUp`, `OutputOnly` |
| `SpiSerialBusV2` | — | 4 MHz, `PolarityLow` (CS **active low**), SPI mode 0 |

**`GpioInt` comes first, `GpioIo` second.** So in GPIO index terms:

* index 0 → the **interrupt** line
* index 1 → the **reset** line

The stock driver does:

```c
gpiod = devm_gpiod_get_index(dev, NULL, 0, GPIOD_OUT_LOW);   /* index 0 = IRQ line, as an OUTPUT */
if (IS_ERR(gpiod)) {
        dev_err(dev, "Failed to get power GPIO 0: %d\n", error);
        return error;                                     /* → probe dies, no device node */
}
```

It asks for the interrupt line and asks for it as an output; gpiolib refuses, probe returns,
`/dev/focal_moh_spi` is never created. Nothing was ever "guessed" electrically — and on the
machines where this fails, the driver never touched the sensor at all.

Verified on the test machine:

```
ACPI gpiod_count=2
  gpio[0] line=835        # interrupt, 512 (chip base) + 323 (group 14 * 32 + 3)
  gpio[1] line=526        # reset,     512 + 14
SPI set: mode=0 bpw=8 hz=1000000 cs=0 irq=171
```

## Working recipe: **do not touch GPIO at all**

On this board the sensor is already powered and out of reset: the `GpioIo` descriptor is
`PullUp`, and the firmware `_INI` has already switched both pads to GPIO mode. So the driver
does not need to drive anything — it only needs to not fail when there is no GPIO property.

Base your module on **`alt/focal_spi.c`** from
[vobademi/FTEXX00-Ubuntu](https://github.com/vobademi/FTEXX00-Ubuntu) (contributed by
@ctfdavis). The differences that matter:

| | stock `focal_spi.c` | `alt/focal_spi.c` |
|---|---|---|
| reset GPIO | `devm_gpiod_get_index(dev, NULL, 0, …)` — hard requirement | `devm_gpiod_get_optional(dev, "reset"/"power"/"enable", …)` — skipped when absent |
| SPI mode | `SPI_MODE_0 \| SPI_CS_HIGH` (inverts the ACPI low-active CS) | `SPI_MODE_0` |
| clock | 4 MHz | **1 MHz** |
| IRQ | required | optional |

This board has no `_DSD` (no `reset-gpios` property), so all named lookups return NULL and the
driver performs **zero** GPIO operations. That is the configuration that works here — chip ID
read, enroll, verify, and reboot all succeed.

Do **not** "improve" this by adding a reset pulse. The `-2` path is what kept the device from
ever coming up; a wrong line driven as reset is the failure mode that can reset the machine.

## Verification ladder (no finger required until step 4)

Do these in order — each step is cheap and eliminates a layer, so you never end up asking
someone to press a sensor that was never reachable.

1. **Probe + pin truth.** Add these lines to `focal_spi_get_gpio_config()`:

   ```c
   dev_info(dev, "ACPI gpiod_count=%d\n", gpiod_count(dev, NULL));
   /* for i in 0..count-1: gpiod_get_index(dev, NULL, i, GPIOD_ASIS) → print desc_to_gpio(), then gpiod_put() */
   ```

   Expect `gpiod_count=2` here. Index 0 = interrupt, index 1 = reset.
   (`scripts/dump-acpi-fprt.sh` extracts the ACPI device block if you want the pin numbers
   from firmware instead of from the kernel.)

2. **SPI settings read back** after `spi_setup()`: `mode=0 bpw=8 hz=1000000 cs=0 irq=…`.

3. **Read the chip ID** — one SPI frame, no finger, lowest possible risk:

   ```
   sudo ./focal_driver_open_test      # from the ubuntu_spi repo, or write 30 lines yourself
   # → buff[0..7]=93 91 … ; get chipid=0x9391 ; "unknown device"
   ```

   `unknown device` only means the tool's built-in ID table is older than this die. The
   criterion is *a non-zero chip ID came back over SPI*.

4. **Only now** enroll. 15 presses (three of them reported `enroll-swipe-too-short`) produced
   `enroll-completed` here; `enroll-stage-passed` repeating a dozen times without
   `enroll-completed` is normal, not a hang. Then `fprintd-verify` → `verify-match`,
   `systemctl reboot` → module autoloads and the enrolled finger still works.

## libfprint (closed source) notes

* You need the SPI-enabled `libfprint` package; it cannot be built from source because the
  matching engine is proprietary. Obtain it yourself; this repo does not ship or mirror it.
* Repackaging for a newer distro (Ubuntu 26.04 here) needs: version bumped above the
  distro's `libfprint-2-2`, renamed deps (`libgusb2`→`libgusb2a`, `libglib2.0-0`→`libglib2.0-0t64`),
  the bundled `fprintd.service` replaced by a `systemd` override that allows
  `/dev/focal_moh_spi`, and `DEBIAN/md5sums` recomputed (the original package ships bad sums).
* **`apt-mark hold libfprint-2-2` may silently fail.** It prints *"set to hold"* while
  `dpkg --get-selections libfprint-2-2` still reports `install`. Verify with:

  ```bash
  dpkg --get-selections libfprint-2-2 | grep -w hold
  ```

  Without the hold, an `apt upgrade` replaces the proprietary library with the distro one and
  the reader disappears with no error message.

* Fingerprint `sudo` only works in a **local active session**. Over SSH the polkit check
  fails (`Remote=yes`) and PAM falls back to a password prompt — that is expected and is not
  evidence that the sensor is broken.

## Tested on

| | |
|---|---|
| machine | One-Netbook mini laptop (`SYSTEM_PRODUCT_NAME` in DMI, BIOS 5.19 07/27/2021) |
| sensor | FocalTech FTE6600 on `\_SB.PC00.SPI1` (`pxa2xx-spi.7`), chip ID `0x9391` |
| OS | Ubuntu 26.04.1 LTS, kernel 7.0.0-43-generic |
| module | DKMS `focaltech-spi-dkms` 1.0.3 (`alt/focal_spi.c` + `patches/focal_spi-diag-only.patch`) |
| result | enroll `enroll-completed`, verify `verify-match`, survives reboot |

`patches/focal_spi-diag-only.patch` is the only code change made on top of `alt/focal_spi.c`:
+30 lines of `dev_info` diagnostics and `dev_dbg`→`dev_info`. **No behavioural change.**

## License & credits

* `patches/*` and any kernel code here: **GPL-2.0** (derived from FocalTech's driver,
  `Copyright (c) 2024 Focaltech Systems (ShenZhen) Co., Ltd.`; `alt/focal_spi.c` variant by
  @ctfdavis; packaging by @vobademi). Copyright notices retained.
* Documentation in this README: CC0-1.0.
* No proprietary binary, no decompiled vendor code, no vendor datasheet material.

---

## 中文摘要

壹号本这类白牌小本上的 FocalTech **FTE6600（SPI）** 指纹，之前普遍被判成"ACPI 没有引脚定义、
驱动只能瞎猜、Linux 没救"。实测结论相反：

* ACPI 的 `_CRS` 里 **GpioInt（中断脚）排在 GpioIo（复位脚）前面**，官方驱动 `get_index(dev,NULL,0)`
  拿到的是中断脚、还要求当输出用，gpiolib 直接拒绝 → `Failed to get power GPIO 0: -2` → probe 退出，
  设备节点从来没建出来过。
* 这块板的传感器本来就上电、复位已释放（`GpioIo` 是 `PullUp`，固件 `_INI` 已把引脚切到 GPIO 模式），
  所以**一次 GPIO 都不要碰**反而能通：用 `alt/focal_spi.c`、`SPI_MODE_0`（不要 `SPI_CS_HIGH`）、1 MHz。
* 验证顺序：探清 `gpiod_count` 与各 index 行号 → 回读 SPI 参数 → **读芯片 ID**（不用按手指）→ 最后才注册。
* `apt-mark hold libfprint-2-2` 会假成功，必须用 `dpkg --get-selections … | grep -w hold` 复核。
* 闭源 libfprint 不在本仓库、也不要镜像转载（上游 `ubuntu_spi` 就是因 DMCA 下架的）。
