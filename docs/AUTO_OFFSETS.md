# 签名偏移配置

App 启动时识别当前 machine 与 build，并按下列顺序加载已签名 profile：

1. **本地缓存**：读取并验证
   `Library/Caches/offsets_profiles/<machine>-<build>.signed.v4.json`。
2. **内置 profile**：目标为 `iPhone18,4` / `24B156` 时，使用应用资源中的
   `profiles/iPhone18,4-24B156.signed.v4.json`。应用程序仍会验证签名，再原子写入缓存。
3. **远程兜底**：下载
   `https://lara-f2.pages.dev/v1/profile/<machine>/<build>.json`，验证后原子写入缓存。

远程响应必须通过内置 Ed25519 公钥验签及 machine/build 校验；无效数据不会进入缓存。
网络不可用且没有有效缓存或适用的内置 profile 时，初始化会失败关闭，不应用未验证偏移。

## 内置文件校验

指定的 `iPhone18,4-24B156.signed.v4.json` 原件为 18,315 字节，SHA-256：

```text
9c020b8418746091ba341c375ba67a8741f3e869037b512831c08b0eaa6f3f5a
```

> 校验值仅用于识别打包原件；签名与 profile 内容仍由 App 的 profile verifier 校验。

需要替换内置 profile 时，应先确认新文件来自可信签名源且 machine/build 完全匹配；不要以未签名
JSON 或其他设备的配置替代。
