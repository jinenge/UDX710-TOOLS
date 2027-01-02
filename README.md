# 进恩哥系统 WIFI 管理控制台 V4.0.4

基于 [LeoChen-CoreMind/UDX710-TOOLS](https://github.com/LeoChen-CoreMind/UDX710-TOOLS) 二次定制的 UDX710 管理后台，适配进恩哥系统。

- 官网：<https://jinenge.us.kg>
- 源码仓库：<https://github.com/jinenge/UDX710-TOOLS>
- 更新发布：<https://github.com/jinenge/UDX710-TOOLS/releases>
- GitHub 加速下载：<https://github.jinenge.us.kg>

## 默认账号与 WiFi 参数

### 后台登录

| 项目 | 默认值 |
| --- | --- |
| 后台地址 | <http://192.168.1.1/> |
| 登录密码 | `admin` |
| 用户名 | 本控制台只有密码输入框，没有独立用户名；如页面或系统要求填写账号，可输入 `admin`，后端实际只校验密码 |

后台密码在**首次初始化数据库、且数据库中没有 `auth_password_hash` 时**自动设置为 `admin`。

> 注意：OTA 更新包只替换后台程序和页面，不会删除或覆盖现有 `6677.db`。如果你的设备以前已经修改过后台密码，升级后仍使用原密码；只有全新初始化、数据库被删除，或主动执行密码重置后，才会恢复为 `admin`。

忘记后台密码时，可在设备终端或 Web 终端执行：

```sh
cd /home/root/6677
HASH=$(printf '%s' 'admin' | sha256sum | awk '{print $1}')
sqlite3 6677.db "DELETE FROM config WHERE key='auth_password_hash'; INSERT INTO config(key,value) VALUES('auth_password_hash','$HASH'); DELETE FROM auth_tokens;"
```

执行后使用密码 `admin` 登录，所有已登录 Token 会被清除。

### 默认 WiFi

| 项目 | 默认值 |
| --- | --- |
| 2.4G WiFi 名称 | `jinenge.us.kg` |
| 5G WiFi 名称 | `jinenge.us.kg` |
| WiFi 密码 | `password` |
| 2.4G 信道 | 自动信道（脚本默认 `0`） |
| 5G 信道 | 自动选频（当前实测稳定落在 `149`；固定 149 在部分驱动上会初始化失败） |
| 2.4G 无线模式 | 802.11n / 40MHz（稳定模式） |
| 5G 无线模式 | 802.11ax / 80MHz（默认稳定模式，兼容 802.11ac） |

`password` 只有 8 位，仅用于首次初始化或恢复默认，进入后台后请尽快修改为自己的强密码。

OTA 升级为了避免更新过程中无线断连，**不会强制覆盖当前正在使用的 WiFi 名称和密码**。升级后如需立即恢复上述默认 WiFi，请进入“WiFi 管理”页面，点击“恢复默认 WiFi”；也可以在页面中分别修改 2.4G 和 5G 的名称、密码、信道与模式。

## V4.0.4 更新内容（流量校准）

- 流量统计页新增“已用流量校准”：当设备统计与运营商账单不一致时，可直接填写当前实际已用流量，例如套餐 100GB、账单已用 10GB，填写 `10` 后页面立即显示已用 `10GB`、剩余 `90GB`。
- 校准采用“手动目标值 + 保存时设备基准值”的方式：保存后设备后续产生的新流量会继续自动累加，不会把校准值写死。
- 上传、下载、总流量卡片会按设备原有上传/下载比例拆分校准结果，保证页面数据合计一致。
- 流量使用进度、剩余流量和超限断网判断均使用校准后的已用流量。
- 支持一键清除手动校准，恢复为设备实测流量；开启每月清零后，校准值和校准基准会随新计费周期自动重置。
- 后端 `server`、前端页面、版本号和 OTA 包均已统一升级到 `V4.0.4`，本版本为完整 OTA 包。

## V4.0.3 更新内容（前端界面增强）

- 顶部导航所有功能名称常驻显示，不再只显示图标或点击后展开；窄屏自动换行，手机端按网格排列。
- 顶部中间新增实时时钟，显示公历年月日、星期、农历年月日、干支年和生肖。
- WiFi 管理页直接显示 2.4G/5G 当前名称和当前密码，支持密码显隐与一键复制；“设置新 WiFi 密码”仍保持留空表示不修改，避免轮询清空正在输入的新密码。
- 系统监控页改为深色科技风仪表盘，新增 CPU、内存、存储、温度、信号强度、RSRP/RSRQ/SINR、服务小区、Modem/SIM 详情、系统性能进度、快捷功能和系统详情。
- WiFi 状态脚本 `jinen_wifi.sh status` 新增 `band_2g_password`、`band_5g_password` 输出，优先读取配置文件中的密码，兼容从 hostapd 配置读取 `wpa_passphrase`。
- 修复未登录时监控页提前请求导致登录后存储、CPU 核心数和负载短暂不刷新的问题；登录成功后会立即重新加载监控数据。
- 当前 V4.0.3 先提供前端 `dist` 与 WiFi 脚本热更新包；后端 `server` 尚未重新交叉编译，因此 `/api/update/version` 仍可能报告 `4.0.2`。完整 OTA 包需在具备 `aarch64-linux-gnu-gcc` 等工具链的环境中编译后端后再发布。

## V4.0.2 更新内容

- 修复插件存储接口的路由匹配顺序：`/api/plugins/storage/*` 现在会在 `/api/plugins/*` 删除路由之前匹配，解决插件保存配置、读取数据和删除存储时被错误识别为“删除插件”的问题。
- 完善插件商店的本地存储读写、插件界面保存和数据持久化流程，插件测试页可直接验证 `storage.get/set/remove`。
- 后端版本号、前端版本号、`package.json` 与 `package-lock.json` 统一升级为 `V4.0.2`。
- 发布包文件名统一为 `jinenge-udx710-v4.0.2-ota.zip`，旧版 Release 和 OTA 资产继续保留。

## V4.0.1 更新内容

- 修复深色模式下 WiFi 管理页“信道”和“无线模式”下拉选项白底白字、看不清的问题。
- 5G 默认稳定配置调整为自动选频（当前实测落在信道 `149`）、`802.11ax / 80MHz`；其他固定信道和无线模式标记为实验选项。
- 恢复出厂设置不再要求填写密保答案，只需输入当前后台密码；忘记密码仍可使用原有找回密码流程或终端重置。
- 语言切换只保留“简体中文”和“繁體中文”，移除 English；繁体模式会同时转换界面文案和页面内硬编码中文。
- 版本号升级为 `V4.0.1`，旧版设备检查更新时会提示本版本。

## V4.0.0 更新内容

- 顶部导航改为图标优先：未选中功能只显示图标，当前功能展开名称。
- 默认进入“系统监控”，刷新后不再停留在旧的 Hash 页面。
- 版本号统一为 `V4.0.0`。
- “检查更新”改为读取本仓库 GitHub Releases，支持 `V4.0.1`、`4.0.10` 等语义化版本比较。
- 只有 GitHub Release 版本**高于当前版本**时，才显示新版本提示、Release 附件和远程更新地址模式。
- 当前版本与最新 Release 相同时，只提示“已是最新版本”，不再显示可下载/可更新的远程地址；仍保留“本地文件”手动上传 OTA 的入口。
- GitHub Release 下载地址会自动在前面拼接 `https://github.jinenge.us.kg/` 加速前缀，例如：

  ```text
  https://github.jinenge.us.kg/https://github.com/jinenge/UDX710-TOOLS/releases/download/V4.0.1/jinenge-udx710-v4.0.1-ota.zip
  ```

  后端下载时会先尝试加速地址；如果加速域名不可解析或连接失败，会自动回退到原始 GitHub 地址。若 `github.jinenge.us.kg` 尚未配置 DNS 或反向代理，需要先在域名服务商添加解析并部署 GitHub 加速服务。

- 新增/完善 WiFi 管理：2.4G/5G 名称、密码、信道、模式、开关和重启热点。
- WiFi 名称支持用户自由自定义；修复状态定时刷新时把正在输入的 WiFi 名称或密码清空的问题。
- 已连接 WiFi 设备支持名称备注、IP 地址、实时速率和 ARP 信息展示。
- 系统监控页底部入口改为“进恩哥系统官网”。
- 顶部 Logo、标题、七彩炫酷主题和手机端自适应已适配。

## OTA 更新说明

Release 中的 `jinenge-udx710-v4.0.4-ota.zip` 是**管理后台 OTA 更新包**，用于替换设备上的：

- `/home/root/6677/server`
- `/home/root/6677/dist/`
- `/home/root/6677/jinen_wifi.sh`

它不替换内核、rootfs、驱动和 `6677.db` 数据，不是整包刷机固件。

### 后台手动更新

1. 打开 `http://192.168.1.1/`。
2. 进入“系统更新”。
3. 选择“本地文件”，上传 `jinenge-udx710-v4.0.4-ota.zip`。
4. 依次执行上传、解压、安装；安装脚本会自动备份旧文件并重启后台。

### GitHub Releases 更新

在“系统更新”页点击“检查更新”，页面会读取最新 Release：

- 如果最新版本高于当前版本：显示新版本说明、ZIP 资产和远程下载地址，可点击“使用 ZIP 包更新”。
- 如果版本相同：提示当前已是最新版本，不显示在线更新地址；如需重装，请使用“本地文件”上传 OTA ZIP。
- 如果 GitHub 加速地址不可用，可改用“本地文件”上传已经下载好的 ZIP 包。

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
