# OVO for macOS

OVO 是 MIT 开源的原生 macOS 菜单栏应用，把本地 HTTP 服务映射到好记的开发地址，例如 `https://studio.test`。当前实现使用 SwiftUI / AppKit，最低运行目标为 macOS 12.0。

源码构建仍需 Swift 6.0 或更新工具链。已生成同时包含 Intel（x86_64）与 Apple Silicon（arm64）的 Universal 通用包，两种架构的最低运行目标均为 macOS 12.0。编译、打包与当前 Apple Silicon 系统上的回归已完成，Intel 真机、macOS 12 运行及系统授权仍待验证。兼容性修改与验证边界见 [macOS 12 兼容性记录](qa/macos-12-compatibility.md)。

## 当前实现

- 430 pt 紫色主面板、430 pt 左侧详情和 12 pt 间隔；小屏自动转为单栏，短屏内容可滚动。
- 仅显示菜单状态栏图标，不显示 Dock 图标。面板与详情使用原位渐隐渐显；展开、收起和切换均不平移。
- 自动列出正在运行的开发服务，点“添加”就用项目文件夹名得到一个 HTTPS 地址。也可以手动添加、编辑、暂停、置顶、搜索、复制地址和在浏览器打开。删除和忽略可以撤销。
- 地址跟着项目文件夹走，端口变了自动跟上；也可以改为固定端口。
- 每个地址只有一个状态，“正常”表示端口可以连接，不代表应用本身健康。首页最多出现一张待处理卡片。
- “这台 Mac”集中显示 .test 域名、80/443 入口和本机证书。80 或 443 被其他程序占用时说明是哪个程序，端口空出来后自动恢复；OVO 不关闭其他程序。
- 新地址默认 HTTPS。原有 HTTP 地址保持不变，可在详情里改用 HTTPS。
- 关闭面板或切换站点时保留未提交草稿；Escape 先收起详情，再收起整个面板。支持 Command-N / F / S。
- 使用已确认的 23 枚 ImageGen 多色 PNG，网关为实心路由器，文档为实心折角页。
- 原有 HTTP/HTTPS 反向转发、WebSocket 转发、Hosts 管理块、根证书和 launchd 本机端口服务继续使用。
- 站点配置写盘成功后才更新运行规则；收藏、暂停、恢复、删除和普通 HTTP 路由变更都不重启网关。出现证书未覆盖的新 HTTPS 域名时，先签好新证书，再只替换 HTTPS 监听器；已打开的连接和 WebSocket 不断，失败时恢复原证书。
- 地址总有回应：服务没启动、站点已暂停或地址没有设置时，浏览器显示说明页并在恢复后自动打开；非浏览器请求得到简短的 503 或 404。响应带 `X-OVO-Status` 头。用 HTTP 访问 HTTPS 站点会跳转到 HTTPS。
- 暂停站点保留它的 Hosts 记录，恢复时不需要授权。待处理的 Hosts 记录只影响所属站点，不阻止网关启动。

新建站点建议使用 `.test` 域名，也支持 `local.zjzw.cn` 等自定义域名；新增和编辑均检查域名格式与重复域名，不限制后缀。上游支持 `http://localhost:5173`、`localhost:5173`、`5173`、`127.0.0.1:5173` 和带端口的 IPv6 loopback 地址。入口端口 80/443/9080/9443 不可作为上游，避免循环转发。已有 JSON 规则向后兼容，名称、收藏与图标缺失时使用默认值。

### 怎样认出项目

- 用 libproc 读取当前用户自己进程的名称、监听端口、可执行文件路径和工作目录。不需要 root，不读命令行参数和项目文件，不向发现的服务发请求，数据不离开这台 Mac。
- 只列出常见开发运行时（Node、Bun、Deno、Python、Ruby、PHP、Java、.NET、Elixir 等）和从项目文件夹内启动的程序。系统目录、编辑器扩展、数据库端口、调试端口和 49152 以上的临时端口不列出。Docker 端口认不出项目，需要起名。
- 面板打开时每 2 秒查看一次。面板关闭时不轮询服务，有请求到达时由网关查找当前端口。
- 项目只有一个新端口时自动跟随；有多个时询问并记住。原端口被另一个项目占用时显示等待页，不会把请求转过去。
- 固定端口的地址只检查端口能否连接，不发送数据，且仅在面板打开时检查。
- 旧版创建的站点保持固定端口。服务运行时，可在详情里改为“跟随项目”。

`.test` 域名只需授权一次。首次配置会写入 `/etc/resolver/test`，把所有 `.test` 查询交给端口服务里的本机 DNS（`127.0.0.1:9453`，只回答 `.test`）。之后新增、改名、暂停或删除 `.test` 站点都不需要密码，也不写 Hosts。

- 首次配置在同一次授权里也写入当前站点的 Hosts 记录。如果 VPN 或其他 DNS 工具接管了 `.test`，站点仍可打开，OVO 会按真实解析结果继续使用 Hosts。
- `/etc/resolver/test` 已属于其他工具（例如 Valet、puma-dev）时，OVO 不改动它，继续使用 Hosts。
- 从旧版升级时，现有站点照常工作。在“这台 Mac”中点“启用 .test 免密码”，授权一次即可更新端口服务。
- 移除端口服务时一并删除 OVO 写入的 `/etc/resolver/test`。

自定义域名仍使用 Hosts，保存站点不会立即修改它。在“这台 Mac”中点“开始设置”或“继续设置”并完成所需 macOS 授权后，OVO 将启用站点的域名写入 `/etc/hosts` 的 `# OVO BEGIN` / `# OVO END` 管理区块，例如 `127.0.0.1 local.zjzw.cn`，仅影响当前 Mac；区块外的记录保留。

有自定义域名时，从“这台 Mac”进入“自定义域名的 Hosts 记录”，可查看关联站点、实际 IP 和待写入／已写入／待删除状态。记录由持久化的站点配置和系统 OVO 管理区块共同恢复；即使原站点已删除或改名，尚未清理的旧映射仍会显示。

- “修改域名”进入关联站点编辑，保存后返回 Hosts 记录；应用时移除旧映射、写入新映射。映射目标固定为 OVO 本机入口 `127.0.0.1`，项目端口仍在站点中配置。
- “删除记录”保留站点，并将 `managesHosts: false` 持久化到规则；后续保存、重启或配置网关不会自动写回。可用“恢复记录”撤销。暂停的站点保留已有映射；没有映射的，恢复站点后再写入。
- “应用到 Hosts”统一请求系统授权，也可在删除最后一个站点后单独清理遗留记录。取消或失败会保留待应用更改，刷新实际状态后可重试。
- 管理区块外的同名记录只提示，不修改。授权期间如检测到 Hosts 被其他程序改动，会停止覆盖并提示刷新重试。
- 预览模式只模拟内存中的 Hosts 应用流程，不写系统配置。

## 构建与运行

```sh
cd macOS
swift build
./Tools/package-app.sh
open .build/app/OVO.app
```

受限构建环境可以指定临时缓存和构建目录：

```sh
CLANG_MODULE_CACHE_PATH=/private/tmp/ovo-swift-cache \
  swift build --disable-sandbox --scratch-path /private/tmp/ovo-build -c release
OVO_SCRATCH_DIR=/private/tmp/ovo-build OVO_BUILD_CONFIGURATION=release \
  ./Tools/package-app.sh dist/OVO-next.app
```

默认应用包使用本机 ad-hoc 签名，不等于 Developer ID 签名或 notarization。正式签名可通过 `OVO_CODESIGN_IDENTITY` 设置。

生成同时支持 Intel 和 Apple Silicon 的 Release 通用包：

```sh
swift build -c release --arch arm64 --arch x86_64 -debug-info-format none
OVO_BUILD_CONFIGURATION=release OVO_BUILD_ARCH=universal \
  ./Tools/package-app.sh dist/OVO-macOS12-universal.app
ditto -c -k --sequesterRsrc --keepParent \
  dist/OVO-macOS12-universal.app dist/OVO-macOS12-universal.zip
```

打包脚本通过 SwiftPM 查询产物目录，默认打包当前机器的架构。可将 `OVO_BUILD_ARCH` 设置为 `arm64`、`x86_64` 或 `universal`；主程序和端口服务都会检查所需架构，缺少任一种时停止打包。仅打 Intel 包时，构建使用 `--arch x86_64`，打包使用 `OVO_BUILD_ARCH=x86_64`。使用不同构建系统或已有产物时，可通过 `OVO_BUILD_DIR` 直接指定包含两个可执行文件及 `Ovo_Ovo.bundle` 的目录。

## 首次配置

1. 启动你的开发服务，在菜单栏面板里点“添加”。没有自动出现的服务可以手动添加。
2. OVO 打开“这台 Mac”，列出这次会做的改动。
3. 点击“开始设置”。HTTPS 站点先按需请求管理员授权，将根证书导入系统钥匙串，再由 OVO 请求原生证书信任授权。这两步可能分别弹窗；完成后再按需配置本机入口和 OVO 管理的 Hosts 记录。
4. 三项都显示就绪后，点“打开 …”。

设置完成或手动开启转发后，OVO 下次启动会自动转发；关闭“转发全部地址”后不会。“登录时启动”需要 macOS 13 或更新版本。

保存配置本身不自动提权。取消授权后站点保留，之后可继续配置。删除站点后留下的域名记录可以稍后清理，不影响其他站点。应用不修改系统代理或 VPN 设置，也不负责启动用户的开发服务器。

如果曾在证书阶段看到 `The authorization was denied since no user interaction was possible` 或“写权限错误（-61）”，请使用更新后的应用重新点击“继续设置”并完成系统授权。应用分别处理导入所需的写权限和信任所需的交互授权；重试会精确识别已经导入的同一张证书。取消信任时，已导入的公钥证书会保留供重试，站点与草稿保留。真实授权成功仍需在本机确认，见[证书信任授权修复记录](qa/certificate-trust-authorization.md)。

端口服务的版本记录在 LaunchDaemon 配置的 `OVO_SERVICE_VERSION` 中；需要更新已安装的服务时，同时提高它和 `TestDomainSetup.serviceVersion`。它只在 loopback 上把 `127.0.0.1:80` 转发到 `127.0.0.1:9080`，把 `127.0.0.1:443` 转发到 `127.0.0.1:9443`。根私钥保存在本机钥匙串中。

## 隔离预览

```sh
.build/debug/Ovo --preview-window
.build/debug/Ovo --preview-expanded
OVO_PREVIEW=1 OVO_PREVIEW_PANEL_AUTO_OPEN=1 .build/debug/Ovo
```

设置 `OVO_PREVIEW_CONFLICT=1` 或 `OVO_PREVIEW_FIRST_RUN=1` 可预览端口冲突和首次使用。预览使用示例服务，不查看真实进程。

把全部页面画成图片：`OVO_SNAPSHOT_DIR=/tmp/ovo swift test --filter PanelSnapshotTests`。自动构建也会附上这些图片。

前两项使用独立预览窗口；第三项显示真实菜单栏交互。所有预览都有“示例数据”标识，不读取或保存真实站点，不修改 Hosts、信任、helper 或偏好，不真的打开示例开发地址。关闭草稿只保存在当前进程内，退出应用会丢弃未提交草稿。

QA 应用包可在 Info.plist 中添加 `OVOPreviewMode = true`（窗口）或 `OVOPreviewMenuBar = true`（菜单栏），并使用独立 Bundle ID；两者同时存在时菜单栏模式优先。所有模式均隐藏 Dock 图标。当前 `dist/OVO-Preview.app` 与 `dist/OVO-Menu-Preview.app` 都使用菜单栏预览，独立窗口可通过上面的命令或回归工具构建。正常交付包不含这些键。

## 验证

```sh
swift test --filter 'SiteConfigurationTests|MenuPanelGeometryTests'
swift test --filter 'RootCertificateTrustTests|CertificateTrustPolicyTests|SystemSetupTests'
```

第二条命令覆盖证书授权与配置顺序。系统写入和信任验证均使用注入替身，不修改钥匙串、信任库、Hosts 或 helper；测试通过不能代替真实 macOS 授权与浏览器 HTTPS 验收。

原有完整测试中的 `certificateManagerBuildsHTTPSIdentity` 会创建测试钥匙串条目与证书，并在结束时清理。网络测试需要允许本机 loopback 监听。不要把 UI 预览或单元测试当作管理员安装、浏览器证书信任与端到端系统集成验收；本轮证据见 `qa/native-menu-implementation.md`。

当前仍待后续完成/验证：系统接入完整移除与回滚、配置导入导出、真实授权取消／端口冲突／唤醒恢复、多屏与 VoiceOver 深度验收、Developer ID 签名和 notarization。完整产品方向见 `../docs/product-v2.md`。
