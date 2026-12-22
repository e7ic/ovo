# 原生菜单动画回归

此目录保存真实 NSWindow + SwiftUI 的测量工具及修复前后证据，不参与应用编译。普通几何单元测试只验证终点，不能替代这个动画检查。

## 重现与检查

1. `python3 macOS/Tools/AnimationRegression/build.py` 在临时目录创建隔离 QA 应用，不修改工作区源代码；构建输出 `QA_APP` 路径。
2. 将旧的 `/private/tmp/ovo-animation-trace.jsonl` 移走。用 CUA `cua.getApp(QA_APP)` 启动。包已强制示例数据模式，不接触真实网关设置。
3. 用原生 UI 点击一个站点；切换另一站点；Escape 收起；快速 Command-N → Escape → Command-N。每个完整场景留出约 0.8 秒采样。
4. `python3 macOS/Tools/AnimationRegression/analyze.py`。右主面板相对窗口右边界的位置或宽度偏差超过 1 物理像素会失败；没有变化采样则退出 2，不能视为通过。

探针不发布 UI 状态，每次变更采样约 0.8 秒、60 Hz，结束后写 JSONL。它记录 NSView 布局与 Core Animation presentation 坐标及转换校准。采样不能捕捉两帧之间的瞬时变化，也不能保证 SwiftUI 私有渲染子树中每个像素都不动，因此仍需实际视觉检查。快速反向过程会截短中间场景，检查最后场景必须包含完整稳定帧。

### 菜单栏模式与 fade 检查

添加 `--menu-bar` 可构建真正使用菜单状态栏图标的 QA 应用；默认仍为方便稳定测量的独立窗口。菜单栏包同时设置 `OVOPreviewMode=true` 和 `OVOPreviewMenuBar=true`，仍只使用示例数据。构建脚本只构建，不自动启动应用。

新增采样字段：`observedLayerOpacity` / `observedPresentationOpacity` 是探针到宿主根层之间可见 CALayer 祖先 opacity 的乘积；`observedAncestorCount` / `presentationAncestorCount` 标明层数及具有 presentation 层的数量。没有 presentation 层时使用对应 model opacity，没有可观测层时 opacity 为 null。另记录 `windowAlpha` 和 `activationPolicy`（regular=0、accessory=1、prohibited=2）。这些指标可辅助检查淡入淡出与应用入口模式。

SwiftUI 的 opacity 可能在私有渲染子树中实现，并不经过探针的 CALayer 祖先；因此 opacity 始终为 1 不代表没有 fade，geometry 分析 PASS 也不能证明 fade 的视觉效果。必须配合实际画面确认原位渐隐渐显，以及菜单状态栏图标存在、Dock 图标不存在。`analyze.py` 仅判断几何稳定性。

## 当前 fade 验证

### 黑框检查

`build.py --slow-fade` 仅在临时副本中把详情动画放慢到 3 秒，并提供 QA 专用 `OVOQAShadow` Info 键，可在同一可执行文件上切换系统阴影做对照。普通构建仍使用 180 ms，生产源代码不读取此键。阴影开启的原生窗口轮廓独立于 SwiftUI opacity；当前生产菜单及窗口均禁用 `hasShadow`，圆角细描边仍随内容淡化。CUA 的窗口截图捕获应用内容，不包括桌面上由 WindowServer 合成的外阴影，因此内容截图与几何 trace 不能独立证明用户整屏截图里的黑框已消失。复核时需观察真实桌面的动画中间帧。

当前 fade 版本的采样保存在 `fade-after.jsonl`。两种 QA 模式运行时 activationPolicy 均为 1；25 组主面板检查通过，最大偏移为 0，可见详情的采样坐标同样保持固定。两种模式分别记录到 244 / 63 帧透明度介于 0.01 与 0.99 之间的详情图层。使用 `analyze.py fade-after.jsonl` 可复核几何稳定性。连续 CUA 交互在独立窗口完成，菜单模式因失焦隐藏造成工具定位限制，不代表完整状态栏点击往返已通过自动化验收。

## 历史证据：修复平移动画中的抖动

- `before.jsonl`：原版首次展开，45 帧，最大横向偏移 84.426 物理像素，失败。
- `single-animation-only.jsonl`：只去掉 SwiftUI 根布局动画，46 帧，最大偏移 221 像素，仍失败。这排除了“仅移除重复动画就足够”的假设。
- `after.jsonl`：再将两列内容约束到每一帧的实际窗口宽度并向右对齐，首次展开 47 帧、详情切换 48 帧、Escape 收起 49 帧均为 0 像素偏移；快速展开/收起/再展开的最后场景 48 帧也为 0。

可直接复核：

```sh
python3 macOS/Tools/AnimationRegression/analyze.py macOS/Tools/AnimationRegression/before.jsonl
# exit 1: FAIL
python3 macOS/Tools/AnimationRegression/analyze.py macOS/Tools/AnimationRegression/after.jsonl
# exit 0: PASS
```

根因：HStack 的两列固有宽度 872 pt 超出仍为 430 pt 的宿主窗口时被居中，加上 SwiftUI 根布局动画与 AppKit 窗口尺寸动画不同步，右列先偏移后归位。修复使用 GeometryReader 显式约束当前可用宽度、topTrailing 对齐，并由 AppKit 单独负责窗口尺寸动画。没有新增阻断点击的延时或修改站点状态。

以上三个 trace 属于此前的平移动画修复，不能作为后续改为 opacity fade 的验证证据。
