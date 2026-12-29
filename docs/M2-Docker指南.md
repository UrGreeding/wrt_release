# 兆能 M2：Docker 装到 U 盘（extroot）部署指南

适用固件：`UrGreeding/wrt_release` 编的 `zn_m2_immwrt`，2026-12-23 及以后的版本（带 Docker 支持）。
后台地址 `10.10.9.1`，以下命令都在 M2 的 SSH 里以 root 执行，除非特别说明“在电脑上”。

---

## 给 AI 助手的说明（让别的大模型照着部署时）

如果你是按这份指南帮用户部署的 AI 助手，请遵守：

1. **按顺序一节一节做**，每段命令执行完，对照文中写的“应该看到”核对输出；对不上就停下，把输出给用户看，不要自己改命令硬往下走。
2. **会清空数据或重启的命令，执行前先问用户**：第 2 节刷机、第 3 节 `sgdisk` / `mkfs.ext4`、第 4 节的 `reboot`、第 10 节的格式化。
3. **第 3 节先用 `lsblk` 确认 U 盘的设备名和容量**，并让用户确认那就是要清空的 U 盘；设备名不是 `sda` 时，把后面所有命令里的 `sda` 换掉。绝不要对 `mtdblock*`、`ubi*`、`mmcblk*` 做分区或格式化（那是路由器自己的存储）。
4. 固件和本地软件源（`packages_zn_m2_immwrt_*.tar.gz`）**必须是同一次编译的**（文件名里的日期一致）。
5. 不要从网上软件源装 `kmod-` 开头的包；不要改 `/etc/config/network`、`firewall`、`openclash`（指南没要求的都别动）。
6. 连接方式：`ssh root@10.10.9.1`（M2 的 SSH，密码或密钥由用户提供）。

---

## 0. 先看懂整体做法

M2 的闪存（NAND）放不下 Docker：Docker 程序装好后约 200MB，容器和镜像更大。所以：

| 放在哪 | 放什么 |
|---|---|
| M2 闪存（固件） | 系统本身 + Docker 要的**内核模块**（固件里已经带好，`docker_deps`） |
| U 盘第 1 个分区 `extroot`（4GB，ext4） | 系统的“可写区”（overlay）。之后用 opkg 装的软件，包括 **Docker 程序**和 **lucky**，都装在这里 |
| U 盘第 2 个分区 `usbdata`（剩下全部，ext4） | **Docker 的镜像、容器、数据**（`/mnt/usbdata/docker`），以及本地软件源（`/mnt/usbdata/feed`） |

为什么分两个区：以后升级固件，第 1 区要清掉重来，但第 2 区的镜像和容器**不受影响**，重装 Docker 后容器还在。

固件里不带的大插件也装在这里：M2 闪存只有 128MB，**lucky**（约 24MB）从 2026-12-26 起不进固件，要用就按第 7 节装到 U 盘上。

Docker 程序不从网上的软件源装（那个是 24.10 版，和固件对不上），而是装**和固件同一次编译出来的安装包**：每次编译都会在 Release 里发布一个 `packages_zn_m2_immwrt_<内核版本>_<日期>.tar.gz`（本地软件源），10.10.10.10 上的固件文件夹里也有一份。

**一定要用同一次编译的固件和软件源。** 刷了哪天的固件，就用哪天的 `packages_*.tar.gz`。

---

## 1. 准备

- **U 盘或 USB 硬盘**：建议 32GB 以上、质量好的（Docker 会频繁写盘，劣质 U 盘容易坏）。USB 硬盘或固态最好。**里面的东西会被全部清空。**
- **固件**：10.10.10.10 上 `/mnt/h1/backup/m2/新固件-<日期>/` 里的
  - `immortalwrt-qualcommax-ipq60xx-zn_m2-squashfs-sysupgrade.bin`（刷机用）
  - `packages_zn_m2_immwrt_<内核>_<日期>.tar.gz`（本地软件源，第 5 步用；2026-12-29 这版是 `packages_zn_m2_immwrt_6.18.68_26.12.29_10.45.02.tar.gz`）
  - `docker-ipk/`：从软件源里挑出来的 Docker 相关 9 个 ipk（dockerd 29.6.1、docker、containerd、runc、tini、libseccomp、luci-app-dockerman、luci-lib-docker、中文包），备用
  - `lucky-ipk/`：从软件源里挑出来的 lucky 3 个 ipk（lucky、luci-app-lucky、中文包），第 7 节用
  - 另有**不带 Wi-Fi 的版本**，在单独的文件夹 `新固件-<日期>-不带WiFi/` 里，刷机文件名带 `nowifi`，软件源叫 `packages_zn_m2_nowifi_immwrt_…`。步骤一样，但刷了哪一版，就要用**同一个文件夹**里的软件源和 ipk，两版不要混用
  - `zn_m2_immwrt.config`：这次编译的完整配置（核对用）
  - 也可以在 GitHub 的 Release 页面下载：<https://github.com/UrGreeding/wrt_release/releases>（标签以 `_zn_m2_immwrt` 结尾的）
- 电脑上能用 `ssh`、`scp`（Windows 10/11 自带）。

---

## 2. 刷固件

1. 后台 → 系统 → 备份/升级：先**下载备份**。
2. 上传 `…zn_m2-squashfs-sysupgrade.bin` 刷机。
3. 刷完进 `http://10.10.9.1`，确认能上网。

刷完先登录看一下 Docker 的内核模块在不在（有输出就对）：

```sh
ls /lib/modules/*/ | grep -E '^(veth|br_netfilter|ip_vs)\.ko'
```

---

## 3. U 盘分区、格式化

**插上 U 盘**，先确认它叫什么（一般是 `sda`）：

```sh
lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINT
```

看 SIZE 对得上你的 U 盘，记下名字。下面假设是 `/dev/sda`，**不是的话把命令里的 sda 都换掉**。

如果它已经被自动挂载了（MOUNTPOINT 有内容），先卸载：

```sh
umount /dev/sda1 /dev/sda2 2>/dev/null
```

分成两个区，第 1 区 4GB，第 2 区用剩下的全部（**会清空整个 U 盘**）：

```sh
DISK=/dev/sda
sgdisk -Z $DISK
sgdisk -n 1:0:+4G -t 1:8300 -c 1:extroot \
       -n 2:0:0   -t 2:8300 -c 2:usbdata $DISK
sleep 3
mkfs.ext4 -F -L extroot ${DISK}1
mkfs.ext4 -F -L usbdata ${DISK}2
lsblk -o NAME,SIZE,FSTYPE,LABEL $DISK
```

最后一条应该看到 `sda1  4G  ext4  extroot` 和 `sda2  …  ext4  usbdata`。

---

## 4. 把系统可写区搬到 U 盘（extroot）

```sh
DISK=/dev/sda

# 4.1 第 2 区：开机自动挂到 /mnt/usbdata
eval $(block info ${DISK}2 | grep -o -e 'UUID="\S*"')
uci -q delete fstab.usbdata
uci set fstab.usbdata="mount"
uci set fstab.usbdata.uuid="${UUID}"
uci set fstab.usbdata.target="/mnt/usbdata"
uci set fstab.usbdata.enabled="1"

# 4.2 第 1 区：作为系统可写区（/overlay）
eval $(block info ${DISK}1 | grep -o -e 'UUID="\S*"')
uci -q delete fstab.extroot
uci set fstab.extroot="mount"
uci set fstab.extroot.uuid="${UUID}"
uci set fstab.extroot.target="/overlay"
uci set fstab.extroot.enabled="1"
uci commit fstab

# 4.3 把现在的可写区内容（你的全部设置）复制到第 1 区
mkdir -p /tmp/extroot
mount ${DISK}1 /tmp/extroot
tar -C /overlay -cf - . | tar -C /tmp/extroot -xf -
sync
umount /tmp/extroot

reboot
```

重启后（约 1～2 分钟）重新 SSH 登录，检查：

```sh
df -h /overlay /mnt/usbdata
```

- `/overlay` 那一行的“文件系统”是 `/dev/sda1`、大小约 4G → **extroot 成功**。
- `/mnt/usbdata` 是 `/dev/sda2` → 数据区挂好了。

如果 `/overlay` 还是 `ubi…`（几十 MB），说明没切过去，看第 10 节“常见问题”。

---

## 5. 放本地软件源

**在电脑上**（PowerShell），把这次固件对应的软件源传到 M2：

```powershell
scp "packages_zn_m2_immwrt_*.tar.gz" root@10.10.9.1:/mnt/usbdata/
```

（文件在 10.10.10.10 的固件文件夹里，或者 GitHub Release 下载。Windows 的 scp 不认 `*` 时写完整文件名。）

**回到 M2 的 SSH：**

```sh
rm -rf /mnt/usbdata/feed && mkdir -p /mnt/usbdata/feed
tar -xzf /mnt/usbdata/packages_zn_m2_immwrt_*.tar.gz -C /mnt/usbdata/feed

# 生成本地源配置（每个有 Packages.gz 的目录算一个源）
find /mnt/usbdata/feed -name Packages.gz | sed 's|/Packages.gz$||' | sort | \
  awk '{printf "src/gz local%d file://%s\n", NR, $0}' > /etc/opkg/customfeeds.conf
cat /etc/opkg/customfeeds.conf

# 先停用网上的软件源，避免混进 24.10 版的包；本地源不签名，关掉签名检查
[ -f /etc/opkg/distfeeds.conf ] && mv /etc/opkg/distfeeds.conf /etc/opkg/distfeeds.conf.off
sed -i 's/^option check_signature/# option check_signature/' /etc/opkg.conf

opkg update
```

`opkg update` 应该每个 `local…` 都显示 `Updated list of available packages`，没有报错。

**备用办法**：不用整个软件源，只传 `docker-ipk/` 文件夹到 `/mnt/usbdata/docker-ipk/`，然后执行
`opkg install /mnt/usbdata/docker-ipk/*.ipk`。这 9 个包的其他依赖固件里都已经有了（2026-12-23 这版核对过）。

---

## 6. 安装、设置 Docker

```sh
opkg install luci-app-dockerman luci-i18n-dockerman-zh-cn
```

会自动带上 `dockerd`、`docker`、`containerd`、`runc` 等。装完检查：

```sh
opkg list-installed | grep -E '^(dockerd|docker|containerd|runc|luci-app-dockerman) '
df -h /overlay     # 用掉两三百 MB 正常
```

把 Docker 的数据放到第 2 区，然后启动：

```sh
mkdir -p /mnt/usbdata/docker
uci set dockerd.globals.data_root='/mnt/usbdata/docker/'
uci commit dockerd
/etc/init.d/dockerd enable
/etc/init.d/dockerd restart
sleep 10
docker info | grep -E 'Server Version|Storage Driver|Docker Root Dir|Cgroup'
```

应该看到：
- `Storage Driver: overlay2`
- `Docker Root Dir: /mnt/usbdata/docker`

试跑一个容器（要从 Docker Hub 下载，失败的话先做第 8 节）：

```sh
docker run --rm hello-world
```

出现 `Hello from Docker!` 就全部成功了。

网页管理：后台 → **Docker** 菜单（容器、镜像、网络都能在网页上管）。

---

## 7. 装 lucky（可选）

lucky（内网穿透、端口转发、DDNS）约 24MB，M2 闪存放不下，固件里不带，和 Docker 一样装到 U 盘（第 1 区）上。要先做完第 4、5 节（extroot、本地软件源）。

```sh
opkg install luci-app-lucky luci-i18n-lucky-zh-cn
/etc/init.d/lucky enable
/etc/init.d/lucky start
opkg list-installed | grep -E '^(lucky|luci-app-lucky) '
```

装完后台会多出 **服务 → Lucky** 菜单。不用整个软件源时，把 `lucky-ipk/` 文件夹传到 `/mnt/usbdata/lucky-ipk/`，执行 `opkg install /mnt/usbdata/lucky-ipk/*.ipk` 也行。

lucky 自己的设置（转发规则、DDNS 等）建议在它的网页里**导出备份**，升级固件或换 U 盘后导入就行。

---

## 8. 拉镜像下载慢或失败

Docker Hub 在国内经常连不上。M2 本机的流量一般会走 OpenClash；如果拉镜像还是失败，让 Docker 直接走 OpenClash 的代理端口（OpenClash 设置里的 HTTP 端口，默认 7890）：

```sh
uci set dockerd.proxies.http_proxy='http://127.0.0.1:7890'
uci set dockerd.proxies.https_proxy='http://127.0.0.1:7890'
uci set dockerd.proxies.no_proxy='localhost,127.0.0.1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16'
uci commit dockerd
/etc/init.d/dockerd restart
```

---

## 9. 让局域网访问容器

用 `-p 路由器端口:容器端口` 发布端口，比如：

```sh
docker run -d --name nginx-test --restart unless-stopped -p 8080:80 nginx:alpine
```

电脑上打开 `http://10.10.9.1:8080` 能看到 nginx 页面就对。试完删掉：`docker rm -f nginx-test`。

Docker 默认挡住了 WAN 口（外网）访问容器，只有局域网能访问。要从外网访问，用 Lucky 或端口转发另外做。

**选端口时避开路由器自己在用的**：80/443（后台）、53（DNS）、7890～7895（OpenClash）、9993（ZeroTier）等。

---

## 10. 常见问题

**重启后 `/overlay` 没切到 U 盘**
- `logread | grep -iE 'extroot|block|mount'` 看原因。
- U 盘没认出来：`lsblk` 看不到 sda → 换个 USB 口或 U 盘再试。
- `UUID mismatch` / `extroot: …not match`：第 1 区是别的系统用过的，按第 3、4 步重新格式化第 1 区再做一次。

**拔掉 U 盘会怎样**
- M2 会退回闪存里原来的设置启动，路由功能正常，只是 Docker、lucky 和后来装的软件暂时没了。插回 U 盘、重启就恢复。
- 不要在开机运行时直接拔，先关机。

**升级固件**（重要，按顺序做）
1. 刷机**之前**先关掉 extroot，让新固件从闪存启动：
   ```sh
   uci set fstab.extroot.enabled='0'
   uci commit fstab
   ```
   （第 1 区里装的 Docker 程序是旧固件那次编的，不能带到新固件上用。）
2. 刷新固件，选**保留配置**。刷完从闪存启动，路由功能和设置都在。
3. 重新做一次：
   - 第 3 步只格式化第 1 区：`mkfs.ext4 -F -L extroot /dev/sda1`（**不要动 sda2**）
   - 第 4 步（4.2、4.3，4.1 也可以照做一遍）
   - 第 5 步：用**新固件那次的** `packages_*.tar.gz`
   - 第 6 步：装 Docker，`data_root` 设回 `/mnt/usbdata/docker/`
   - 第 7 步：用 lucky 的，再装一次 lucky，设置不在的话导入之前的备份
4. 第 2 区的镜像和容器都还在，`docker ps -a` 能看到，`docker start 名字` 就能起来（设了 `--restart unless-stopped` 的会自动起来）。

**恢复网上的软件源**（装别的软件时）

```sh
mv /etc/opkg/distfeeds.conf.off /etc/opkg/distfeeds.conf
opkg update
```

网上源是 24.10 版：纯网页（luci-）的包一般能用；`kmod-` 开头的不要从网上源装。装完可以再停用。

**内存**：M2 是 1GB 内存，Docker 后台自己占 100MB 左右，跑几个轻量容器没问题。`free -m` 看剩余；剩余长期低于 100MB 就少跑几个容器。

**完全不要 Docker 了**：后台 → Docker 里删掉容器；`/etc/init.d/dockerd disable`；想彻底还原就删掉 `fstab.extroot` 那一节（`uci delete fstab.extroot; uci commit fstab`）后重启，回到闪存。
