# Reference Fixtures

这些文件来自上游 Aegis Android 项目，仅用于兼容性验证。

| 文件 | 来源 | 说明 |
|---|---|---|
| `vault.md` | `Aegis/docs/vault.md` | Vault 格式与加密说明 |
| `aegis_plain.json` | `Aegis/app/src/test/resources/com/beemdevelopment/aegis/importers/` | 明文备份，content v1 |
| `aegis_encrypted.json` | 同上 | 密码加密备份，测试密码 `test` |
| `aegis_plain_grouped_v2.json` | `Aegis/app/src/test/resources/com/beemdevelopment/aegis/vault/` | content v2，旧 `group` 字段 |

## 注意

- `vault.md` 是从上游仓库复制的原文，其中的相对/绝对链接（如 `/app/...`、`/docs/...`、`diagram.svg`）指向 Aegis Android 仓库，在本目录中不一定能解析，这是正常的。
- 这些是公开测试数据，不是真实用户 secret。
- `aegis_encrypted.json` 的测试密码是 `test`，仅用于本地兼容性测试。
- 不要把真实用户备份提交到仓库。
- 上游 Aegis 使用 GPLv3；复用代码/资源需遵守相应许可证。
