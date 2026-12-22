# 证书信任授权修复记录

2026-09-20。用户在原生菜单应用中点击“配置并启动”后，截图中的错误为：

```text
启动失败：7:108: execution error:
SecTrustSettingsSetTrustSettings:
The authorization was denied since no user interaction was possible. (1)
```

## 原因与调用路径

原流程把本机端口服务、Hosts 同步和 `security add-trusted-cert` 放在同一份提权脚本中，由 `osascript` 的 `do shell script … with administrator privileges` 执行。脚本的管理员授权不能替代证书信任所需的 GUI 授权上下文，因此可能在证书阶段出现上述错误；此前完成的 Hosts 或端口服务操作不会自动回滚。

Apple DTS 在[对应问题的讨论](https://developer.apple.com/forums/thread/671582)中解释了这类调用环境问题，并建议 GUI 应用直接使用 Security framework 的钥匙串和信任设置 API。该建议要求正常的用户授权，不表示可以静默授予系统级证书信任。

第一版修复在 GUI 中直接调用 `SecItemAdd` 写入 System.keychain，再请求原生信任。但用户再次实测报“证书信任失败：写权限错误（-61）”，证明这一版没有解决整个系统配置流程。

`SecItemAdd` 的证书分支会调用 `SecCertificateAddToKeychain`；文件钥匙串写入的 `EACCES` 最终映射为 `errSecWrPerm`。此 Mac 的 `/Library/Keychains` 是 `root:wheel 0755`，System.keychain 是 `root:wheel 0644`。信任授权不能替代写入系统钥匙串所需的文件权限。源码证据：[SecItem.cpp](https://github.com/apple-oss-distributions/Security/blob/main/OSX/libsecurity_keychain/lib/SecItem.cpp#L4932)、[AtomicFile.cpp](https://github.com/apple-oss-distributions/Security/blob/main/OSX/libsecurity_filedb/lib/AtomicFile.cpp#L557)、[SecBase.cpp](https://github.com/apple-oss-distributions/Security/blob/main/OSX/libsecurity_keychain/lib/SecBase.cpp#L302)。

当前流程先读取并校验公钥证书，固定为同一份 DER 数据。`SystemSetupManager` 在后台通过管理员授权运行 `security add-certificates`，只导入证书；随后回到 GUI MainActor 激活应用，通过 `SecTrustSettingsSetTrustSettings` 请求管理员域的 SSL 信任。只有验证通过后才继续 Hosts / helper 配置。不会把私钥交给提权脚本，也不会修改授权策略或钥匙串文件权限。

导入前后用只读 Security 查询检查系统钥匙串中的完整 DER。`security add-certificates` 对重复证书返回失败，因此导入报错后仅在确证同一张证书已经存在时视作幂等成功；取消始终停止流程，其他错误不吞掉。实现依据：[Apple security 工具的导入逻辑](https://github.com/apple-oss-distributions/Security/blob/main/SecurityTool/macOS/keychain_add.c#L451)。

## 行为约束

- 保持 HTTPS / SSL 服务端用途的信任范围：安装设置、安装后的验证和状态检测均使用 `SecPolicyCreateSSL(true, nil)`，不扩大为所有用途的根证书信任。
- 合并配置先导入证书并申请信任，再执行 Hosts 和端口服务操作。取消任一授权都会停止后续操作；站点和草稿保留。
- 安装与重试不再先按 `OVO Root CA` 名称删除旧证书；同一证书已存在时继续申请信任。取消信任不触发证书删除。导入已成功、信任被取消时，证书可能以未受信任状态留在钥匙串中。
- 只有原生信任设置成功且实际 HTTPS 信任验证通过，才继续启动。系统错误保留错误码，取消和无法显示授权界面有独立提示。
- 配置开始前和失败后重新读取实际状态。证书信任、Hosts 或端口服务部分成功时保留已完成工作，下一次按剩余状态重试；该流程不承诺跨步骤事务回滚。

## 针对性回归

在 `macOS` 目录运行：

```sh
swift test --filter 'RootCertificateTrustTests|CertificateTrustPolicyTests|SystemSetupTests'
```

受限构建环境可使用独立缓存目录：

```sh
CLANG_MODULE_CACHE_PATH=/private/tmp/ovo-swift-cache \
  swift test --disable-sandbox --scratch-path /private/tmp/ovo-build \
  --filter 'RootCertificateTrustTests|CertificateTrustPolicyTests|SystemSetupTests'
```

这些 suite 覆盖无效 PEM / DER、精确证书匹配、重复导入、授权取消、授权交互不可用、信任后置验证失败、SSL 策略、证书单独重试、合并操作顺序和独立证书入口。

所有证书添加、信任修改与验证操作以及提权脚本执行均通过注入替身检查，不调用真实系统写入。测试会使用临时文件；合并配置测试可读取当前 Hosts 以生成脚本文本，但不会改写 Hosts、安装 helper 或修改钥匙串和信任库。策略测试只读取 Security framework 创建的策略属性。

修复前的配置调用回归触发了截图中的相同错误：证书单独重试仍进入提权脚本。策略回归也已确认失败：实际 Basic X.509 OID 为 `1.2.840.113635.100.1.2`，与安装使用的 SSL OID `1.2.840.113635.100.1.3` 不一致。

第一版执行结果：14 项注入测试、3 个 suite 全部通过，release 和打包验证通过；但随后的真实安装反馈为 -61，因此这些结果只能证明已覆盖的调用契约，不能证明安装可用。

本轮修复前执行 `swift test --filter certificateImportPrecedesGUITrustToAvoidSystemKeychainWriteDenial`：测试在真实 `applyConfiguration` 调用链中注入系统写权限边界，编译通过，运行失败为 `Caught error: system(-61)`。这锁定了导入必须先取得管理员权限的流程回归。

导入修复后，29 项测试、3 个 suite 全部通过，release 构建、四个应用包的严格签名检查和 ZIP 检查通过。上一应用包备份在 `/private/tmp/ovo-before-keychain-import-fix-npfn1mzt/OVO-next 2.app`。

只读现场探针验证了真实 Security 查询返回数组的解析：沙盒外 `SecKeychainOpen=0`、`SecItemCopyMatching=0`，返回 5 张公钥证书，同一 OVO DER 匹配为 true。沙盒内曾返回无条目，不能把沙盒可见性当作实际系统状态。

实际测试使用 `CLANG_MODULE_CACHE_PATH=/private/tmp/ovo-native-module-cache`，Swift scratch 目录为 `/private/tmp/ovo-native-build`。`SecKeychainOpen` 的已知弃用警告来自明确指定传统 System 钥匙串的只读查询，不能误改为查询默认用户钥匙串。

## 系统集成验证边界

本轮用户亲自在更新后的应用中执行了授权。初次授权后的即时验证曾显示“证书尚未获得 HTTPS 信任”；稍后对同一根证书的只读检查为：user 设置无条目，admin 设置为 SSL server / trustRoot，系统 SSL 验证通过。随后同一原生应用显示“本地网关已开启”“本机证书受信任”，站点目标为 HTTP 200。因此没有改为手写信任设置解析，也没有放宽为所有用途信任；保留系统 SSL 评估，并对授权后的短暂状态传播做有界异步重试。

受控回归用 `false → false → true` 验证结果复现了旧逻辑立即抛错；修复后仅申请一次授权，每次新建 `SecTrust` 评估，失败后间隔 100 ms，最多等待 20 次（约 2 秒）。持续失败仍报错，取消等待立即退出，不重复授权。包括有界失败和取消在内，最终 31 项针对性测试全部通过。

最终 release 再次构建成功，四个应用包通过严格签名检查、ZIP 完整性检查通过。当前使用的 `OVO-next 2.app` 已更新并重新启动，恢复其已有网关转发；此次恢复未申请证书或其他管理员授权。更新前包保存在 `/private/tmp/ovo-before-trust-retry-wo64l9r6/OVO-next 2.app`。

真实 HTTPS 检查使用系统 curl、显式解析到 loopback，未关闭 TLS 验证，也未指定自定义 CA：

```sh
/usr/bin/curl --noproxy '*' --resolve 'zhaolu.local.zjzw.cn:443:127.0.0.1' \
  --head --max-time 8 --silent --show-error --output /dev/null \
  --write-out 'HTTP %{http_code}; TLS verification %{ssl_verify_result}\n' \
  https://zhaolu.local.zjzw.cn/
```

更新前、最终版本重启并恢复转发后，两次输出均为 `HTTP 200; TLS verification 0`。这是当前用户、当前站点的真实成功证据，不代表所有系统版本、浏览器和运行时均完成验收。真实授权由用户完成；代理没有代替用户确认权限。

取消授权的系统集成路径仍待人工验收：确认用户取消证书授权时不会新增 Hosts / helper 操作，重试后可以继续完成剩余步骤。注入测试已覆盖取消顺序与错误传播，但没有触发真实系统取消授权。
