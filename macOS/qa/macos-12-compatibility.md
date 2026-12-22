# macOS 12 兼容性调整

2026-10-26：将原生应用最低运行目标从 macOS 14.0 调整为 12.0。

## 修改

- `Package.swift` 和应用 `Info.plist` 一致声明 macOS 12.0。
- 将未被当前菜单入口引用的 `CleanMenuWorkspace.swift` 加入已有旧界面排除列表，移除正式构建对 Charts、SettingsLink 等新版界面 API 的依赖；保留旧源码。
- macOS 13 及以上保留 NSHostingController 的 sizingOptions 设置；macOS 12 使用原有宿主布局与显式面板几何。
- 设置页在 macOS 13 及以上保留 grouped Form、LabeledContent，在 macOS 12 使用可滚动表单与标签行。
- 使用兼容的单参数 onChange 和 ScrollView 的 showsIndicators 参数。
- 使用 Animatable + ViewModifier 观察详情透明度与变更序号，淡出完成后再收窄窗口。过期回调按序号丢弃，快速反向也有可完成的动画值；减少动态效果时立即完成。没有用固定延时推测动画结束。
- 证书信任传播等待改用 `Task.sleep(nanoseconds:)`，保留 100 ms 等待与取消行为。

## 已验证

验证环境为 Apple Silicon、macOS 27.0、Xcode 自带 Swift 6.4。部署目标与实际运行的系统版本不同。

```sh
cd macOS
CLANG_MODULE_CACHE_PATH=/private/tmp/ovo-macos12-module-cache \
  swift build --build-system native --disable-sandbox --manifest-cache local \
  --cache-path /private/tmp/ovo-macos12-spm-cache \
  --scratch-path /private/tmp/ovo-macos12-build -c release
CLANG_MODULE_CACHE_PATH=/private/tmp/ovo-macos12-module-cache \
  swift test --build-system native --disable-sandbox --manifest-cache local \
  --cache-path /private/tmp/ovo-macos12-spm-cache \
  --scratch-path /private/tmp/ovo-macos12-build \
  --skip certificateManagerBuildsHTTPSIdentity
OVO_SCRATCH_DIR=/private/tmp/ovo-macos12-build OVO_BUILD_CONFIGURATION=release \
  OVO_BUILD_DIR=/private/tmp/ovo-macos12-build/arm64-apple-macosx/release \
  ./Tools/package-app.sh dist/OVO-macOS12.app
```

- Debug 与 Release 编译成功。初次 arm64 验证显式使用 native；打包脚本现已通过 SwiftPM 查询默认构建系统的目录，也可用 OVO_BUILD_DIR 指定已有产物。
- 65 项测试、7 个 suite 通过，覆盖 HTTP/WebSocket、上游状态保留、站点配置、Hosts、几何与注入替身的证书授权流程。网络测试需要沙箱外的本机 loopback 监听权限。跳过会创建钥匙串条目的 `certificateManagerBuildsHTTPSIdentity`。
- `vtool -show-build` 确认应用与端口服务二进制的 `minos` 均为 12.0；打包清单也是 12.0。
- Release 包通过 `codesign --verify --deep --strict`，使用本机 ad-hoc 签名。Swift 运行库扫描没有要求额外复制的库；主程序不链接 Charts。
- 在临时 QA 源码副本中将三个 macOS 13 版本分支门槛改为 99，强制执行旧系统宿主布局、表单和标签行；没有在生产代码加入调试开关。隔离预览中验证详情展开、站点切换、Escape 收起、快速 Command-N → Escape → Command-N，以及草稿保留和设置页布局。
- 原生几何探针共记录 465 帧；8 组主面板检查通过，布局与 presentation 横向偏差、宽度偏差最大均为 0 物理像素。快速反向的中间组只有 1–2 帧，最终组分别有完整的 48/47 帧；完整收起场景最终宽度为 430 pt，展开为 872 pt，主面板右边界保持不变。记录见 `macos-12-animation.jsonl`，可用 `Tools/AnimationRegression/analyze.py` 复核。

## 尚未验证

- 没有 macOS 12 真机或虚拟机，不能将当前系统上的目标编译、强制旧分支和预览检查当作 macOS 12 运行验收。
- 真实管理员授权、系统钥匙串导入、交互式信任、端口服务安装、浏览器 HTTPS 及系统升级/卸载未执行。
- 已交付 arm64 与 x86_64 的 Universal 通用包；Intel 真机运行、Developer ID 签名或 notarization 未验证。
- 几何 trace 只证明采样时的布局稳定；静态截图和探针不能完整证明旧系统动画每帧的视觉效果。

API 依据：[Animatable](https://developer.apple.com/documentation/swiftui/animatable)、[NSHostingController.sizingOptions](https://developer.apple.com/documentation/swiftui/nshostingcontroller/sizingoptions)。

## Intel / Universal 打包

同日补充：Intel x86_64 Release 编译成功；另使用当前默认构建系统，以 `--arch arm64 --arch x86_64` 构建 Release 通用产物。首次构建在生成 dSYM 时受到沙箱限制，改用 `-debug-info-format none` 后完成。打包脚本支持显式选择 arm64、x86_64 或 universal，并在写入应用包前检查主程序和端口服务的架构，签名后验证所有架构。

```sh
cd macOS
CLANG_MODULE_CACHE_PATH=/private/tmp/ovo-macos12-universal-module-cache \
  swift build -c release --arch arm64 --arch x86_64 -debug-info-format none --disable-sandbox \
  --manifest-cache local --cache-path /private/tmp/ovo-macos12-spm-cache \
  --scratch-path /private/tmp/ovo-macos12-universal-build
OVO_SCRATCH_DIR=/private/tmp/ovo-macos12-universal-build \
  OVO_BUILD_CONFIGURATION=release OVO_BUILD_ARCH=universal \
  ./Tools/package-app.sh dist/OVO-macOS12-universal.app
ditto -c -k --sequesterRsrc --keepParent \
  dist/OVO-macOS12-universal.app dist/OVO-macOS12-universal.zip
```

交付校验：应用与端口服务都包含 arm64 / x86_64，两种切片的 `minos` 都是 12.0，应用清单最低版本为 12.0，`codesign --verify --deep --strict --all-architectures` 通过。ZIP 解压后再次验证架构和签名。脚本也验证了 Intel 单架构打包路径，并确认缺少 Intel 切片时会拒绝 universal 打包。此次未修改 Swift 业务代码，沿用前述 65 项回归结果；未声称已完成 Intel 真机运行验收。

另将 Universal Release 包复制为独立 QA 包，设置独立 Bundle ID 与 OVOPreviewMode 并重新签名；在当前 Apple Silicon 系统上成功启动，检查示例站点详情展开与 PNG 资源显示正常，然后关闭 QA 应用。正式应用包不包含预览键；此检查没有修改真实规则、Hosts、证书信任或端口服务。
