# AgencyOS HarmonyOS · 0.4.0 开发预览

ArkTS Stage 应用，包名 `ink.agencyos.harmony`，版本码 400。DevEco Studio 26.0.1.450，SDK 26.0.1.130，手机/平板 API 26。声明 INTERNET、GET_NETWORK_INFO（切网恢复）和 VIBRATE（可选触感）。移动页面来自相邻 `AgencyOS-Mobile`，随 HAP 打包。API、Socket.IO 和用户资源需要联网。不是 APK 转换，也不是用浏览器远程加载整个站点。

## 副屏与本机设置

使用同一服务器和账号分别登录电脑与手机。在支持 0.4.0 的桌面团桌生成临时码，使用支持打开自定义链接的系统扫码工具，或从手机首页「连接副屏」粘贴。临时码 5 分钟有效，只提供导航，不切服、不传递登录凭据、不改变席位；确认后再进桌。桌面尚未更新时，可直接从手机团桌打开副屏。沙盘、角色卡、线索、回合、骰盘、主持六类视图按席位与桌面能力显示，默认锁定或只读。配乐仍由主端负责。

「我的 → 客户端设置」支持字号、团桌方向、前台常亮、掷骰触感、节省流量、减少动效、公开草稿、缓存、版本检查和脱敏诊断。手动更新检查只看当前站点 `/harmony-version.json`，未部署时不提供新版本判断。应用不申请相机权限。

## 准备与构建（Windows）

先按共享仓 README 准备匹配的 Web 工作树和依赖；无需 Android 仓库。下面的环境变量仅影响当前 PowerShell。首次运行 Hvigor 可能自动下载它自己的工具依赖。

```powershell
$env:AGENCYOS_ROOT='D:\AI Project\AgencyOS\.agents\worktrees\rc-01-store-01'
$env:DEVECO_HOME='D:\Program Files\DevEco Studio'
python scripts/build.py
node --test tests/origin.mjs tests/export.mjs tests/pair.mjs
```

初次会从 `build-profile.example.json5` 创建不入库的本地配置，不覆盖已有配置。`--prepare` 只生成配置和内置前端，适合第一次用 IDE 打开；后续原生调试可以 `--skip-web` 重用已验证的本地资源。`--mode release` 仅用于检查非调试构建，不代表已具备商店发布资格。产物在 `entry/build/default/outputs/default/`。每次构建会校验 HAP 的 Web 字节、6 个入口和 ArkTS 字节码。未签名包无法安装。

## 可选：DevEco CLI（Windows）

CLI 复用已安装的 Studio。下面从本仓根目录执行，不要求全局安装；已有工具时可跳过前两行。`DEVECO_CLI_STUDIO_PATH` 指向 Studio 根目录，不是 SDK 子目录。

```powershell
New-Item -Type Directory -Force .runtime/deveco-cli | Out-Null
npm.cmd install --prefix .runtime/deveco-cli --ignore-scripts --no-audit --no-fund --save-exact '@deveco/deveco-cli@1.3.12'
$env:DEVECO_CLI_STUDIO_PATH='D:\Program Files\DevEco Studio'
$cli='.\.runtime\deveco-cli\node_modules\.bin\devecocli.cmd'
& $cli --version
& $cli device list
& $cli auth status
```

需要调试签名时，可用以下命令替代下节第 1 步。先准备好本地构建配置，确认只连接自己的目标设备；未登录时由本人在浏览器授权，确认使用自己的开发者团队。已有有效签名则不必重新生成。不要使用 `--force` 覆盖已有材料。

```powershell
& $cli auth login
& $cli signature generate --type debug --product default
```

## 调试与签名

1. 连接开发者模式已授权的目标手机。在 DevEco Studio 打开本仓，File → Project Structure → Project → Signing Configs，登录本人账号并启用 Automatically generate signature，Apply / OK。不要提交本地配置、material、证书、Profile、密钥或口令。不要把调试包当成发行包。
2. `python scripts/build.py --skip-web`，确认出现 `entry-default-signed.hap`。保持 debug 构建，运行至选服页。只有调试应用选中 USB 测试服才开启 ArkWeb 本机调试；不要使用真实账号做此项测试。日常使用两个预置 HTTPS 站点或可信自托管 HTTPS 根地址，不支持路径前缀、国际化域名、IPv6 字面量或忽略证书错误。仅记住 HTTPS 地址。切服会销毁页面，先保存编辑并在“我的”注销。
3. 先按共享仓说明在本机启动新夹具。仅当 HDC 连接的是唯一目标且端口未占用时，建立 `hdc rport tcp:5378 tcp:5378`，点 USB 测试服。确认当前包进程 PID 与 ArkWeb 调试 socket，再执行 `hdc fport tcp:15379 localabstract:webview_devtools_remote_<PID>`。不要连接其他应用的调试端口。
4. 页面停在回环登录页时 `python tests/device.py`。脚本只连接单一的隔离 ArkWeb 页，校验账号标记、双向消息、D100、刷新、手册、地图与注销。另需核对软键盘、返回手势、后台恢复与系统文件选择器。软键盘需真实触控，不能以网页聚焦代替；测试保存时先断开 Playwright，其自动关闭对话框会干扰原生 `prompt` 回执。桌面脚本 `python tests/rehearse.py <HAP>` 可在没有签名时预演交互，不验证设备。
5. 注销后切回选服。用 `hdc fport ls` 核对本次建立的映射；HDC 3.2.0f 的正反向映射都通过 `fport rm` 删除：`hdc fport rm tcp:15379 localabstract:webview_devtools_remote_<PID>` 和 `hdc fport rm tcp:5378 tcp:5378`。再次列出确认清理，正常停止夹具，确认临时库已删除。

## 0.4 验收

先启动共享仓本机临时夹具，不用真实账号。下列 `--archive` 路径以 Chromium 加载 HAP 页面，不能证明原生 ArkWeb 行为；双端另需 `AGENCYOS_ROOT` 中对应的 `apps/web/dist`。测试后按共享仓说明停止夹具，确认临时数据已清理。

```powershell
$hap='entry/build/default/outputs/default/entry-default-signed.hap'
python tests/host_ui.py $hap
python tests/companion_ui.py $hap
python tests/companion_device.py --archive $hap
python tests/rehearse.py $hap
```

真机使用仅限调试描述文件允许的设备。确认签名与原应用匹配后再覆盖安装，不卸载旧版清数据。按上文准备专用 USB 回环登录页后，使用 `python tests/companion_device.py`（不传 `--archive`）做同账号联动。另手测冷、热扫码唤起、系统返回、前后台、切网、屏幕方向、常亮、字号、振动与系统文件选择器。

## 边界

只支持用户选择的文件。由页面生成的本地 Blob/data 文件最大 64 MiB，通过系统选择器分块写入；发生中断时目标可能不完整。不是通用下载器，不申请全盘权限。进程被回收时未保存的编辑和会话可能丢失。应用无后台保活或消息推送。上架、发行证书、隐私合规和其他机型验证不在本版范围。许可见 LICENSE 与上游声明。
