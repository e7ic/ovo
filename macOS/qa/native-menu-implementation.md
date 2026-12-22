# 原生菜单应用实现记录

2026-09-20。范围是将已确认的 macOS-first 网页交互转为原生 SwiftUI / AppKit 菜单应用，并连接现有站点、HTTP/HTTPS 和系统接入模型。

## 已实现

- 右侧主面板、单个左侧详情、窄屏单栏与高度约束；主面板按菜单栏图标所在屏幕的右边界定位。
- 本地站点新增/编辑/删除、搜索收藏、复制/打开、单站点启停、网关启停、系统接入摘要和设置。
- 菜单 session 持有草稿；关闭视图不重建会话，Escape 先关详情。异步保存按提交快照清理，保存期间新的输入保留到对应站点 ID。
- 图标为确认后的 23 枚 ImageGen 原图，包含新路由器网关与面形文档；源文件和原生 bundle 字节校验一致。
- 真配置保存与系统接入分开；保存失败不切换当前运行规则。HTTP 路由/元数据更新通过 RuleStore 生效，HTTPS 名称集合变化显式暂停以更新身份。
- 域名和上游校验、旧 JSON 兼容、逐站点接入状态、HEAD 上游检查与过期响应保护。
- QA 预览窗口和真实菜单栏模式均与真实站点存储、Hosts、证书信任、helper 和偏好写入隔离。

## 验证证据

- Swift 6.2.3，arm64 macOS：debug 与 release 构建通过。
- `SiteConfigurationTests`：13 项测试通过，48 个参数化/具体场景，包含真实本机 HTTP 200 / 302 / 404 / 503 响应，未调用证书或系统安装测试。普通沙箱不允许 loopback 监听，网络用例在获准的本机测试进程中验证。
- `MenuPanelGeometryTests`：4 项通过，覆盖双栏固定右锚点、892 pt 临界宽度、短/窄屏、负坐标显示器。
- CUA 原生窗口目检通过：主面板、430+12+430 双面板、紫色层次和多色图标。最终 Release 截图：[主面板](native-main.png)、[详情面板](native-detail.png)。
- CUA 原生交互通过：编辑 Studio 名称，Escape 收起后重开仍为未保存草稿，Command-S 保存并更新列表；使用 `localhost:4176` 新建 Design，自动建议 `design.test`，规范化上游；收藏、搜索和单站点暂停；滚动详情内容独立于固定底部操作。
- 真实 `NSStatusItem` / `NSPanel` 预览模式成功启动，AX 树确认主面板、3 个示例站点和生成图标资源。失焦会按产品规则收起；当前工具对隐藏菜单窗口的后续截图超时，因此不把全套状态栏外部点击、再次打开和输入法交互列为已验证。
- Release `.app` 的 ad-hoc 签名、23 个 PNG 的 SHA-256、生产 plist 无 QA 模式开关、ZIP 完整性与 `git diff --check` 均检查。

### 点击展开抖动修复（历史版本）

原生逐帧测量中，首次展开重现右侧主面板最大横向偏移 84.426 物理像素。仅移除 SwiftUI 动画仍会偏移；根布局还需按窗口每一帧的实际宽度显式向右对齐。现由 AppKit 单独负责窗口尺寸动画。展开、站点切换、Escape 收起及快速反向操作的采样中，主面板位置和宽度偏移均为 0。测量使用隔离预览数据，未执行系统接入操作；临时探针已移出生产 Sources。[复现工具和原始证据](../Tools/AnimationRegression/README.md)保留了采样方法与边界。修复后的 Release 构建、4 项布局测试、签名与 ZIP 完整性检查通过，发行代码的[最终界面](native-animation-fixed.png)已通过 CUA 检查。

### 原位 fade 与菜单栏入口

按用户后续要求，移除面板打开时的水平偏移及详情展开时的窗口尺寸补间。SwiftUI 只对详情透明度做 180 ms 过渡，切换内容使用交叉淡化；淡出完成后才缩小透明宿主窗口，快速反向操作通过版本检查避免旧回调误收起新详情。菜单本身只改变 alpha。保留系统“减弱动态效果”设置。

所有入口使用 accessory 激活策略；`LSUIElement=true`。菜单预览优先于普通预览标记，直接创建 NSStatusItem / NSPanel。运行时 trace 的 activationPolicy 均为 1（accessory）。[本轮采样](../Tools/AnimationRegression/fade-after.jsonl)包含真实菜单模式与稳定窗口模式：25 组主面板检查通过，主面板与可见详情的坐标偏移均为 0，详情透明度包含 0 与 1 之间的连续采样。CUA 检查了展开、切换、收起、快速反向，以及改名草稿收起重开后保留。真实菜单初始 AX 树确认成功打开；菜单失焦后隐藏导致工具无法继续定位窗口，自动化连续交互在同一视图的隔离窗口完成，未将完整状态栏点击往返列为已验收。

## 交付

### 淡出黑框修复

用户桌面截图显示详情内容淡化时仍有黑色圆角轮廓。菜单 NSPanel 与独立 QA NSWindow 原先均开启系统阴影；现统一关闭 `hasShadow`，让可见轮廓只来自 SwiftUI 内部随 opacity 过渡的细描边。使用同一 QA 二进制切换阴影开关、放慢至 3 秒观察内容中间帧；正式动画仍为 180 ms。CUA 窗口截图不含 WindowServer 的桌面外阴影，所以未把内容截图检查当作整屏黑框消失的像素级证明。Release 构建及签名/ZIP 检查随应用包更新。

- 正常应用：`dist/OVO-next.app`。
- 压缩包：`dist/OVO-native-menu.zip`。
- 隔离菜单栏预览：`dist/OVO-Preview.app` 与 `dist/OVO-Menu-Preview.app`。这些 QA 包使用独立 Bundle ID 和显式预览 Info 键，正常包不含这些键。独立窗口仅通过显式 QA 参数或回归工具使用。
- 保留此前 `dist/OVO.app` / `OVO-macOS.zip` 历史产物，不混写旧发行包。

## 后续验收与实现

本轮未对用户电脑执行 Hosts 写入、证书信任或 helper 安装。管理员授权允许/取消、真实 HTTPS 浏览器信任、端口冲突和系统卸载需单独端到端验收。HEAD 只证明目标有 HTTP 响应，不证明完整 HTTPS 路由或业务健康。多屏实际切换、输入法候选窗、VoiceOver 和唤醒恢复尚未实测。

完整产品方案里的 HTTPS 域名无中断更新、配置导入导出、接入移除/失败回滚、Developer ID 签名及 notarization 尚未完成；目前是可运行的第一版原生实现，不是全部 P0 发布验收完成。
