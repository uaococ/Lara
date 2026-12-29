<div align="center">
  <img src="lara.png" alt="lara-f2" width="180">
  <h1>lara-f2 · minimal fork</h1>
  <p>基于 <a href="https://github.com/Ping-2o/lara-f2">Ping-2o/lara-f2</a> v1.0.29<br>
  精简版 1.0.29.1</p>
  <p><a href="https://github.com/uaococ/lara-f2/releases">Releases</a> ·
  <a href="https://github.com/uaococ/lara-f2">Source</a></p>
</div>

此分支基于上游 tag `v1.0.29`（commit `8b5c00004960c1723b14475c6e95f948eb3acb7c`）。
版本 1.0.29.1 保留 lara 的内核读写初始化和必要依赖，仅提供以下首页功能：

- **内核读写初始化**：运行漏洞利用；缺少偏移时可获取 Kernelcache；随后以 Hybrid 模式初始化 VFS 与沙盒逃逸。
- **突破 3 个应用限制**：扫描含 `embedded.mobileprovision` 的侧载 `.app`，后台执行并显示进度和结果。
- **OTA 更新控制**：显示 4 个更新守护进程状态，提供禁用 OTA 和启用 OTA + 清理。
- **沙盒令牌**：签发固定为 `read-write` / `/` 的令牌，可复制；令牌本次开机有效。
- **Respring**：先异步 teardown，再显示注销覆盖层。

## 已签名偏移配置

启动时按以下顺序寻找 profile：验证本地缓存；尝试内置的
`iPhone18,4` / `24B156` 签名 profile；最后从
`https://lara-f2.pages.dev/v1/profile/<machine>/<build>.json` 下载并验签缓存。
没有可用的有效签名 profile 时，漏洞利用不会启动。内置 profile 保留用户指定的
18,315 字节原件。

## 构建

需要 macOS 与 Xcode。仓库中的 GitHub Actions 在 `lara-f2-minimal-1.0.29.1` 分支 push、
Pull Request 和手动触发时构建；非 Pull Request 的成功构建会发布 `v1.0.29.1`，IPA
资产名为 `lara_v1.0.29.1.ipa`，release 说明留空。构建脚本会解包最终 IPA 并验证主应用
包含 `group.com.roooot.lara` App Group。具体步骤见 [构建说明](docs/BUILD.md)。

## 许可与致谢

项目按 [GNU AGPL-3.0](LICENSE) 发布，改动基于 Ping-2o/lara-f2 v1.0.29。内核利用
后端及其必要第三方组件保留各自许可证文件；其中 Terminus-derived 代码见
[`lara/kexploit/LICENSE_Terminus.txt`](lara/kexploit/LICENSE_Terminus.txt)，XPF 组件见
[`lara/licenses/LICENSE_XPF.md`](lara/licenses/LICENSE_XPF.md)。

本工具属于内核研究软件，运行可能导致设备重启或数据损坏。仅在你拥有或明确获准测试的
设备上使用，并先核对设备与构建版本是否有有效签名 profile。
