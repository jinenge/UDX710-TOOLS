# 进恩哥系统 WIFI 管理控制台 V4.0.0

基于 [LeoChen-CoreMind/UDX710-TOOLS](https://github.com/LeoChen-CoreMind/UDX710-TOOLS) 二次定制的 UDX710 管理后台，适配进恩哥系统。

- 官网：<https://jinenge.us.kg>
- 源码仓库：<https://github.com/jinenge/UDX710-TOOLS>
- 更新发布：<https://github.com/jinenge/UDX710-TOOLS/releases>

## V4.0.0 更新内容

- 顶部导航改为图标优先：未选中功能只显示图标，当前功能展开名称。
- 默认进入“系统监控”，刷新后不再停留在旧的 Hash 页面。
- 版本号统一为 `V4.0.0`。
- “检查更新”改为读取本仓库 GitHub Releases，支持 `V4.0.1`、`4.0.10` 等语义化版本比较。
- 新增 GitHub Release 信息、更新说明、附件下载和 ZIP 更新包快捷使用。
- 新增/完善 WiFi 管理：2.4G/5G 名称、密码、信道、模式、开关和重启热点。
- 已连接 WiFi 设备支持名称备注、IP 地址、实时速率和 ARP 信息展示。
- 系统监控页底部入口改为“进恩哥系统官网”。
- 顶部 Logo、标题、七彩炫酷主题和手机端自适应已适配。

## OTA 更新说明

Release 中的 `jinenge-udx710-v4.0.0-ota.zip` 是**管理后台 OTA 更新包**，用于替换设备上的：

- `/home/root/6677/server`
- `/home/root/6677/dist/`
- `/home/root/6677/jinen_wifi.sh`

它不替换内核、rootfs、驱动和 `6677.db` 数据，不是整包刷机固件。

### 后台手动更新

1. 打开 `http://192.168.1.1/`。
2. 进入“系统更新”。
3. 选择“本地文件”，上传 `jinenge-udx710-v4.0.0-ota.zip`。
4. 依次执行上传、解压、安装；安装脚本会自动备份旧文件并重启后台。

### GitHub Releases 更新

在“系统更新”页点击“检查更新”，页面会读取最新 Release。若 Release 中包含 ZIP 资产，可点击“使用 ZIP 更新包”，再执行安装。

## 本地构建

前端：

```bash
cd web
npm install
npm run build
```

后端（aarch64 交叉编译）：

```bash
cd src
make -j4
```

构建产物为 `src/build/ofono-server`。OTA 包根目录必须包含 `install.sh`、`server`、`dist/` 和 `jinen_wifi.sh`，因为设备端会解压到 `/tmp/update` 并执行 `/tmp/update/install.sh`。

## 回滚

安装脚本会把旧版文件备份到：

```text
/home/root/6677/backup-jinen-<时间戳>/
```

如后台异常，可使用备份目录中的 `server` 和 `dist` 恢复。

## 致谢

感谢原项目作者 [LeoChen-CoreMind](https://github.com/LeoChen-CoreMind) 及所有贡献者。本仓库仅在原项目基础上进行进恩哥系统定制。
