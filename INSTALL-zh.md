# 安装 / 恢复 / 给自动化 agent 的执行清单（中文）

本文件记录如何在一台 **FocalTech FTE6600（SPI）** 指纹的机器上把传感器跑通，
以及在系统重装、换硬盘、被 `apt upgrade` 冲掉之后如何恢复。
所有命令与期望输出都来自真实机器（One-Netbook 10.1" 迷你本，Ubuntu 26.04，内核 7.0.0-31 / 7.0.0-43 / 7.0.0-44 均实测）。

本文件为 CC0-1.0（与 README 一致）。

---

## 0. 边界声明：本仓库不含、也不分发闭源二进制

- 匹配引擎（带 FocalTech SPI 后端的 `libfprint`）是闭源的，**不在本仓库**，本仓库不镜像、不转存、不提供直链脚本。
- LGPL 义务落在"分发者"身上。自己取得、自己重打包、自己装在自己机器上，不构成发行；把这份组合二进制再分发出去则是另一回事。
- 该组合二进制曾经被公开分发，并于 **2025-10-08** 因 LGPL 合规问题被 DMCA 下架（存档：`github/dmca` 仓库 `2025/10/2025-10-08-libfprint.md`；原仓库 `ftfpteams/ubuntu_spi` 现在返回 **HTTP 451**）。投诉人给出的合规路径只有两条：公开驱动源码，或改成动态加载专有代码。
- 本文只记录"来源、版本、校验值、构建方法"，用于在自有设备上复现。文中出现的第三方 URL 随时可能消失，读者需自行判断合规性并自担风险。

---

## 1. 先证明硬件是它（三步，都不需要手指）

```bash
# 1) ACPI 设备在不在（SPI 传感器不会出现在 lsusb 里）
ls -d /sys/bus/spi/devices/spi-FTE6600:00
cat /sys/bus/spi/devices/spi-FTE6600:00/modalias      # 期望 acpi:FTE6600:
[ -L /sys/bus/spi/devices/spi-FTE6600:00/driver ] && echo "有驱动" || echo "无驱动（正常，本方案才需要装）"

# 2) ACPI 路径与状态（固件确实声明了这颗传感器）
grep -l . /sys/bus/acpi/devices/FTE6600:00/{hid,status} 2>/dev/null
cat /sys/bus/acpi/devices/FTE6600:00/path               # 期望 \_SB_.PC00.SPI1.FPRT
cat /sys/bus/acpi/devices/FTE6600:00/status             # 期望 15（present+enabled）

# 3) 用户态怎么看：装驱动之前必然是零设备
fprintd-list "$USER"                                   # 期望 "No devices available"
gdbus call --system --dest net.reactivated.Fprint \
  --object-path /net/reactivated/Fprint/Manager \
  --method net.reactivated.Fprint.Manager.GetDevices   # 期望 (@ao [],)
```

`FTE3600 / FTE4800 / FTE6600 / FTE6900` 是同一驱动的四个 ACPI ID，流程相同；本文的数值（芯片 ID、GPIO 行号）只对 FTE6600 实测过。

---

## 2. 两半东西各是什么、从哪来

| 组件 | 性质 | 来源 | 本仓库是否包含 |
|---|---|---|---|
| 内核 SPI 驱动 `focal_spi` | GPL-2.0 | FocalTech 原厂驱动；可用版本是社区变体 `alt/focal_spi.c`（@ctfdavis）+ 诊断补丁 | **包含**：`patches/focal_spi.installed.c`（702 行完整源码）、`patches/focal_spi-diag-only.patch` |
| 匹配引擎 `libfprint`（含 SPI 后端） | 主体 LGPL-2.1+，SPI 后端闭源 | 第三方在 Ubuntu 官方 `libfprint-2-2` 基础上把闭源后端编进同一个 `.so` 后重新打包 | **不包含**（见第 0 节） |

判断手上那个 `.so` 是不是带 SPI 后端：`strings` 里出现 `/dev/focal_moh_spi` 才算。

```bash
strings /usr/lib/x86_64-linux-gnu/libfprint-2.so.2.0.0 | grep -c focal_moh_spi   # 期望 >= 1
```

截至 2026-12-12 实测，原仓库 `ftfpteams/ubuntu_spi` 已 451，另有第三方镜像仍可取得该 deb
（`oneXfive/ubuntu_spi`，三条网络路径均可下载且字节一致）。是否使用由读者自行判断。

---

## 3. 校验闸门：哈希对不上就停

这是整份文档里最重要的一条。同一文件名在不同镜像上可能有不同内容，装错轻则不识别设备，重则污染系统库。

| 文件 | 字节 | SHA256 |
|---|---|---|
| `libfprint-2-2_1.94.4+tod1-0ubuntu1~22.04.2_spi_20250112_amd64.deb`（上游 22.04 版，需自行改造） | 806394 | `b48c93c3732f90aabbcc520e5538faeffbb87bb6847a01d03e14ea157f1d36c1` |
| `libfprint-2-2+spi1.deb`（作者按 26.04 改造后的版本，私人保存，不在仓库） | 804088 | `edef4edd4154c79986b69f0033ca501356afa5221848b8afc37e0376c02ced9e` |
| `focal_spi.c`（DKMS 1.0.3-alt1 那份） | 16492 | `0cb75f6bb12e16beeeb143fdef232a9bf67681b2b66343a459c4ac914366cd2e` |

```bash
sha256sum <下载到的文件>      # 与上表不符 → 停止，不要继续
```

国内网络下 `raw.githubusercontent.com` 偶发 `curl: (35) SSL connect error`，可换 jsDelivr 或 ghproxy 镜像；**换镜像后必须重新核对哈希**。

---

## 4. 构建与安装

### 4.1 DKMS 内核模块（GPL，可自由分发）

源码用 `patches/focal_spi.installed.c`（= `alt/focal_spi.c` + 诊断补丁，无行为改动）。

```bash
VER=1.0.3-alt1
sudo mkdir -p /usr/src/focaltech-spi-dkms-$VER
sudo cp patches/focal_spi.installed.c /usr/src/focaltech-spi-dkms-$VER/focal_spi.c
sudo tee /usr/src/focaltech-spi-dkms-$VER/dkms.conf >/dev/null <<'EOF'
PACKAGE_NAME="focaltech-spi-dkms"
PACKAGE_VERSION="1.0.3-alt1"
BUILT_MODULE_NAME[0]="focal_spi"
DEST_MODULE_LOCATION[0]="/kernel/drivers/spi"
AUTOINSTALL="yes"
MAKE[0]="make KERNELDIR=${kernel_source_dir} -C ${dkms_tree}/${PACKAGE_NAME}/${PACKAGE_VERSION}/build"
EOF
printf 'obj-m := focal_spi.o\n' | sudo tee /usr/src/focaltech-spi-dkms-$VER/Makefile >/dev/null

sudo dkms add     -m focaltech-spi-dkms -v $VER
sudo dkms build   -m focaltech-spi-dkms -v $VER     # 失败就停：看 /var/lib/dkms/.../build/make.log
sudo dkms install -m focaltech-spi-dkms -v $VER --force
sudo modprobe focal_spi
ls -l /dev/focal_moh_spi                            # 期望 crw------- root root 10,<N>
```

内核 ≥ 6.12 若报 `asm/unaligned.h` 找不到：把 `#include <asm/unaligned.h>` 改成 `<linux/unaligned.h>`（仓库里的那份已改好）。
Secure Boot 开着的话模块要签名 + `mokutil --import`，否则 `modprobe` 会被拒（`Key was rejected by service`）。

### 4.2 把 22.04 的 deb 改造成当前发行版可用

四步：解包 → 删掉会撞包的文件 → 改 control（版本与依赖）→ 重算 md5sums。

```bash
WORK=$(mktemp -d)
dpkg-deb -R <上游22.04那份>.deb "$WORK/debdir"

# (a) 删掉与 fprintd 包冲突的文件，改用 systemd override
rm -f "$WORK/debdir/usr/lib/systemd/system/fprintd.service"
mkdir -p "$WORK/debdir/etc/systemd/system/fprintd.service.d"
printf '[Service]\nDeviceAllow=/dev/focal_moh_spi rw\n' \
  > "$WORK/debdir/etc/systemd/system/fprintd.service.d/override.conf"

# (b) 版本必须高于发行版、且满足 fprintd 的 Depends (libfprint-2-2 >= 1:1.94.9)
#     实测可用值：1:1.95.1+tod1-0ubuntu2+spi1
sed -i 's/^Version:.*/Version: 1:1.95.1+tod1-0ubuntu2+spi1/' "$WORK/debdir/DEBIAN/control"

# (c) 依赖按当前系统改写：最稳的做法是照抄系统已装 libfprint-2-2 的 Depends
apt-cache show libfprint-2-2 | awk '/^Depends:/{print; exit}'
# 旧名→新名：libgusb2 → libgusb2a (>= 0.3.3)
#            libglib2.0-0 → libglib2.0-0t64 (>= 2.80.0)
#            libssl3 → libssl3t64 ；并补 libfprint-2-tod1 (>= 1:1.95.1+tod1)、libgudev-1.0-0
sed -i 's/^Depends:.*/Depends: <把上面那行改成新名后粘进来>/' "$WORK/debdir/DEBIAN/control"

# (d) 原包 md5sums 是坏的，必须重算
( cd "$WORK/debdir" && rm -f DEBIAN/md5sums && \
  find . -type f ! -path './DEBIAN/*' -printf '%P\0' | sort -z | xargs -0 md5sum > DEBIAN/md5sums )

dpkg-deb -b "$WORK/debdir" libfprint-2-2+spi1.deb
```

### 4.3 安装、锁版本、放行设备

```bash
sudo dpkg -i libfprint-2-2+spi1.deb

# apt-mark hold 会"假成功"：它回一句"设置为保留"，但 dpkg 里可能仍是 install
sudo apt-mark hold libfprint-2-2
dpkg --get-selections libfprint-2-2 | grep -qw hold || echo "!! hold 没生效，先处理"

sudo mkdir -p /etc/systemd/system/fprintd.service.d
printf '[Service]\nDeviceAllow=/dev/focal_moh_spi rw\n' \
  | sudo tee /etc/systemd/system/fprintd.service.d/override.conf >/dev/null
sudo systemctl daemon-reload && sudo systemctl restart fprintd
```

PAM 侧：`grep pam_fprintd /etc/pam.d/common-auth` 应能看到 `auth [success=N default=ignore] pam_fprintd.so`。
没有就 `sudo pam-auth-update --enable fprintd`。

---

## 5. 验证阶梯（前三步都不需要手指）

| 步骤 | 命令 | 期望 |
|---|---|---|
| 1 | `ls -l /dev/focal_moh_spi` | `crw------- root root 10,<N>` 存在 |
| 2 | `dmesg \| grep -i focal` | probe 成功；若用诊断版还会有 `ACPI gpiod_count=2`、`SPI set: mode=0 bpw=8 hz=1000000 cs=0 irq=<n>` |
| 3 | `sudo ./focal_driver_open_test`（可选） | `get chipid=0x9391`；工具不认识这个芯片会打 `unknown device`，**判据是读到了非 0 的 ID** |
| 4 | `fprintd-list "$USER"` | `found 1 devices … FocalTech Systems Co., Ltd fingerprint (press)` |
| 5 | `fprintd-enroll -f right-index-finger "$USER"` | 连续按 12～15 次（中间允许反复 `enroll-stage-passed`、偶尔 `enroll-swipe-too-short`），最后 `enroll-completed` |
| 6 | `fprintd-verify -f right-index-finger "$USER"` | `Verify result: verify-match (done)` |

注册与验证**必须由人在本机按**，每按一次约 1 秒再抬起，别连续快点。
`polkit` 要求本机活动会话：SSH 里跑 `fprintd-enroll` 会被拒（`Remote=yes`），那是预期行为，不代表设备坏。

---

## 6. 六个已知坑（症状 → 原因 → 改法）

1. `dpkg: dependency problems prevent configuration ... libgusb2 / libglib2.0-0`
   → 用的是 22.04 版依赖名。按 4.2(c) 改成 `libgusb2a` / `libglib2.0-0t64` / `libssl3t64`。
2. `fprintd : Depends: libfprint-2-2 (>= 1:1.94.9) but 1:1.94.4+tod1-0ubuntu1~22.04.2 is to be installed`
   → 版本号没抬高。按 4.2(b) 改成 `1:1.95.1+tod1-0ubuntu2+spi1`。
3. `trying to overwrite '/usr/lib/systemd/system/fprintd.service', which is also in package fprintd`
   → 包里带了会撞包的文件。按 4.2(a) 删掉它，改用 `override.conf`。
4. `md5sum: ... 校验和不符` / 包管理器拒装
   → 原包 md5sums 是坏的。按 4.2(d) 重算。
5. 指纹"用了一阵突然消失"、`fprintd-list` 回到 `No devices available`
   → 某次 `apt upgrade` 把闭源库换回发行版了（`apt-mark hold` 假成功最常见）。用 4.3 的 `grep -w hold` 复核，必要时重装 deb。
6. `fatal error: asm/unaligned.h: No such file or directory`（内核 ≥ 6.12）
   → 改成 `<linux/unaligned.h>`。仓库里给的源码已改好。

另有一个**不是坑但常被误判**的现象：官方版驱动 probe 报 `Failed to get power GPIO 0: -2`。
那不是"ACPI 没有引脚定义"，而是驱动拿 index 0 当复位脚要，而那根是中断脚（`_CRS` 里 GpioInt 排在 GpioIo 之前）。
正确做法见 README 的 Root cause 一节：用 `alt/focal_spi.c`，**一次 GPIO 都不碰**。

---

## 7. 回滚

```bash
# ⚠️ --reinstall 无效：版本号被抬高了，必须显式降回仓库版本
V=$(apt-cache policy libfprint-2-2 | awk '/候选|Candidate/{print $2}')
sudo apt-mark unhold libfprint-2-2
sudo apt-get install -y --allow-downgrades libfprint-2-2="$V"
sudo dkms remove -m focaltech-spi-dkms -v 1.0.3-alt1 --all
sudo rm -rf /etc/systemd/system/fprintd.service.d/override.conf
sudo systemctl daemon-reload && sudo systemctl restart fprintd
```

---

## 8. 给自动化 agent 的执行清单

前提：能跑 shell、有 sudo（且知道如何获得授权）、能联网。**顺序执行，每步核对期望输出；任一步不符就停，不要"试试别的办法"。**

硬规则：

1. 第 3 节的哈希不符 → **停**。不要改装别的版本，不要自己"修"二进制。
2. 拿不到闭源库 → **停**，如实报告"该二进制不在公开可获取状态，需本人提供"。不要伪造、不要用发行版 libfprint 顶替（它没有 SPI 后端，`GetDevices` 会一直是空）。
3. 涉及按手指的步骤 → 交给人，并明确说"按 12～15 次，每次约 1 秒"。不要循环催。
4. 在 SSH 会话里，只能做到第 4 步（`fprintd-list` 能看到设备）；注册/验证必须回到本机活动会话。
5. 任何"删除/覆盖系统库"的动作，先 `apt-mark hold` + 记下回滚命令再动手。

执行顺序与验收点：

```
01  核对硬件：spi-FTE6600:00 存在、modalias=acpi:FTE6600:、status=15        → 三个都成立
02  取文件并校验 sha256                                                      → 等于第 3 节表内值
03  DKMS：add / build / install / modprobe                                   → dkms status 有 installed
04  重打包并 dpkg -i                                                         → dpkg-query -W 显示 +spi1
05  apt-mark hold + dpkg --get-selections | grep -w hold                     → 看到 hold
06  override.conf + restart fprintd                                          → systemctl is-active fprintd = active
07  ls -l /dev/focal_moh_spi                                                 → 设备节点存在
08  fprintd-list <user>                                                      → 出现 FocalTech Systems Co., Ltd fingerprint
09  交给人注册 → fprintd-enroll                                              → enroll-completed
10  交给人按一次 → fprintd-verify                                           → verify-match
11  报告：版本串、哈希、设备节点、注册结果、回滚命令
```

—

## 9. 开源替代与后续

- 上游正在做真正的开源后端：`SamSeven777/libfprint-fte3600`（先支持 FTE3600），`vobademi/FTEXX00-Ubuntu` 在跟踪进展。若覆盖到 FTE6600，本方案里的闭源包就可以整个去掉。
- 参考边界：AUR 的 `libfprint-ftexx00` 只放 PKGBUILD、不 host 二进制（License 栏为 `unknown`）。
- 只要闭源包在链路里，就必须记住两件事：**版本号高于发行版**（会被 apt 当官方更新）、**hold 会假成功**（必须 `grep -w hold` 复核）。
