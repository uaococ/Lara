# 构建与验证

## 构建要求

需要 macOS、Xcode 和 iOS SDK；构建脚本还需要 `ldid`（可用 Homebrew 安装）。目标为
`com.roooot.lara`，最低部署版本 iOS 16.0，营销版本 `1.0.29.1`，build number `31`。

```bash
brew install ldid
./scripts/build_ipa.sh
```

脚本生成 `build/lara_v1.0.29.1.ipa`，并保存 Xcode 输出到 `build/xcodebuild.log`。脚本
会将 `Config/lara.entitlements` 签入 IPA 内的应用可执行文件，然后解包最终 IPA 检查
`com.apple.security.application-groups` 是否包含 `group.com.roooot.lara`；检查失败时构建
会失败。

## GitHub Actions

`.github/workflows/build.yml` 支持目标分支 push、Pull Request 和手动触发。PR 仅上传构建
工件；非 PR 构建成功后发布或更新 `v1.0.29.1` release，附加
`lara_v1.0.29.1.ipa`，release 说明保持为空。

## 发版前检查

- 确认 `MARKETING_VERSION`、`scripts/build_ipa.sh`、release 资产名和订阅源版本均为
  `1.0.29.1`。
- 确认目标 bundle ID 为 `com.roooot.lara`，主 App entitlement 含
  `group.com.roooot.lara`。
- 运行完整 IPA 构建脚本，并在最终 IPA 解包后核验 App Group；仅检查源 entitlement
  不足以替代此步骤。
- 在 iPhone Air（`iPhone18,4`）/ build `24B156` 真机检查首页五块顺序、三步初始化、应用
  bypass 后台进度、完整 OTA 页、令牌签发复制、Respring 和前后台生命周期。

本地 Linux 环境不具备 Xcode/iOS SDK，因此 iOS 编译、IPA entitlement 检查及真机验证须由
macOS GitHub Actions 与目标设备完成。
