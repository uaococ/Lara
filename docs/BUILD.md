# 构建与验证

## 构建要求

需要 macOS、Xcode 和 iOS SDK。目标为
`com.roooot.lara`，最低部署版本 iOS 16.0，营销版本 `1.0.29.10`，build number `39`。

```bash
./scripts/build_ipa.sh
```

脚本用 macOS 自带的 `codesign` 签署 IPA 内的应用可执行文件，生成
`build/lara_v1.0.29.10.ipa` 并保存 Xcode 输出到 `build/xcodebuild.log`。随后解包最终 IPA，
验证可执行文件签名和 entitlement plist 可读；App Group 是否存在会被记录，但缺少
`group.com.roooot.lara` 不会阻止生成 IPA。

## GitHub Actions

`.github/workflows/build.yml` 支持目标分支 push、Pull Request 和手动触发。PR 仅上传构建
工件；非 PR 构建成功后发布或更新 `v1.0.29.10` release，附加
`lara_v1.0.29.10.ipa`，release 说明保持为空。

## 发版前检查

- 确认 `MARKETING_VERSION`、`scripts/build_ipa.sh`、release 资产名和订阅源版本均为
  `1.0.29.10`。
- 确认目标 bundle ID 为 `com.roooot.lara`；App Group 为可选项，按最终 IPA 实际状态记录。
- 运行完整 IPA 构建脚本，并在最终 IPA 解包后核验签名与 entitlement plist 可读性。
- 在 iPhone Air（`iPhone18,4`）/ build `24B156` 真机检查首页五块顺序、三步初始化、应用
  bypass 后台进度、完整 OTA 页、令牌签发复制、Respring 和前后台生命周期。

本地 Linux 环境不具备 Xcode/iOS SDK，因此 iOS 编译、IPA entitlement 检查及真机验证须由
macOS GitHub Actions 与目标设备完成。
