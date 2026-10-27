# Linux 命令行批量解密（1.1.0）

`qenc-decrypt-cli`：Linux x86_64 静态程序，CGO_ENABLED=0、GOAMD64=v1，
面向 Ubuntu 24.04 LTS（包括用户提供的 24.04.5 / Linux 7.0.0-39 环境）。
无需安装 Go 或 glibc 依赖。实际平台验证边界见 [本次报告](RELEASE_1.1.0.md)。
Windows 同名 `.exe` 使用相同参数及核心。运行无网络、交互、遥测或自动更新。

兼容已有 QENC Public 1.0.0 `.qage`、`.qpub` 和 `.qkey`，仍是同组任意两把私钥解密，
也接受三把不同私钥，无 PIN。算法、包装、文件格式和完整认证规则不变。
普通 age CLI 和旧 Rust QENC 密文不兼容。

## 命令

```sh
chmod 700 ./qenc-decrypt-cli
./qenc-decrypt-cli --version

# 单个文件（旧接口兼容）。--key 的值是文件路径，不是私钥字符串。
./qenc-decrypt-cli --input ./backup.tar.gz.qage \
  --key /secure/A.qkey --key /secure/B.qkey \
  --output ./backup.tar.gz --json

# 显式指定多个文件。
./qenc-decrypt-cli --input ./one.qage --input ./two.qage \
  --key /secure/A.qkey --key /secure/B.qkey \
  --output-dir ./restored --json

# 只扫描该目录顶层的常规 .qage 文件。
./qenc-decrypt-cli --input-dir ./backups \
  --key /secure/A.qkey --key /secure/B.qkey \
  --output-dir ./restored --json

# 递归扫描，保留目录结构，例如 backups/2026-10/x.qage → restored/2026-10/x。
./qenc-decrypt-cli --input-dir ./backups --recursive \
  --key /secure/A.qkey --key /secure/B.qkey --key /secure/C.qkey \
  --output-dir ./restored --json
```

## 固定行为

- `--input` 可以重复；与 `--input-dir` 互斥。没有位置参数或内置通配符展开。
  `--recursive` 仅适用于 `--input-dir`。扫描仅匹配区分大小写的 `.qage` 后缀，
  不跟随扫描条目的软链接，不读取 FIFO/设备等特殊文件，按路径排序处理。
- 最多一次 10,000 个输入；没有匹配文件时返回参数错误，不报告空批次成功。
- 每次运行读取、解析两到三把私钥一次，随后顺序处理文件，不并行读取所有 payload。
  内容缓冲不随文件大小增长；输入路径和结果列表的内存随文件数量增长。
- 重复私钥内容统一拒绝。密文使用不同密钥组时，使用本次提供的同一组私钥逐个尝试；
  不匹配的文件失败，不自动寻找其他私钥，也不透露哪把私钥匹配。
- `--output` 仅限一个 `--input`，且不能与 `--output-dir` 同用。指定单文件输出时，
  父目录须已存在。省略所有输出选项时，在每个源文件旁输出，去掉 `.qage` 后缀；
  显式输入没有此后缀的文件时，输出追加 `.decrypted`。
- `--output-dir` 自动创建缺失目录。目录扫描保留相对子目录结构；重复 `--input`
  则将各文件直接输出到该目录。如果输出重名、输入重复或输出与本次输入路径冲突，
  整批在写入前拒绝，不按顺序抢占名字，也不自动重命名。
- 新建 Linux 目录为 0700、临时及最终明文文件为 0600，不受更宽 umask 影响；已有目录
  权限不擅自修改。输出路径中的软链接被拒绝。应使用由恢复账号控制的输出目录。
  Windows 新建目录/文件使用已有的受保护当前用户/SYSTEM DACL。
- 保持每文件原子发布、禁止覆盖。只有 header、全部 payload 及 EOF 认证成功后才发布。
  损坏、权限错误、已有目标等单文件失败会继续处理其余文件。结果里的 `output` 是计划
  路径；`ok=false` 时不表示该文件由本次成功生成。失败可能留下新建的空目录。
- Ctrl+C / SIGTERM 停止后续调度，当前文件正常取消会删除临时输出，已经完成的文件保留。
  强制 kill、断电或系统拒绝删除不保证清理。批次并非全部成功才统一发布的事务。
- 仅解密，不自动解压 tar/ZIP、不恢复包内路径、不修改或删除源文件。ZIP 传输封套需要先
  解压取出 `.qage`；压缩归档恢复前仍应检查 MANIFEST 及 RESTORE。

## JSON 与退出码

`--json` 向 stdout 输出恰好一个 JSON 对象，过程中没有进度文本或私钥内容。

单个 `--input` 保留旧 `Result` 结构：`ok`、`code`、`output`、`keyset_fingerprint`、
`message`；解密结果中的 `keyset_fingerprint` 为空，不将其视为已验证的密钥组证明。

多个 `--input`，或任何 `--input-dir`（即使只有一个文件）返回批量结构：

```json
{
  "ok": false,
  "code": "BATCH_FAILED",
  "total": 2,
  "succeeded": 1,
  "failed": 1,
  "skipped": 0,
  "results": [
    {"input":"/backups/a.qage","output":"/restored/a","ok":true,"code":"OK","message":"Decryption completed."},
    {"input":"/backups/b.qage","output":"/restored/b","ok":false,"code":"DECRYPTION_FAILED","message":"Decryption failed."}
  ]
}
```

参数、目录扫描、私钥读取或重复私钥等启动阶段错误返回旧的单个错误对象，没有批次结果。
`results` 只包含已处理项，取消后尚未处理项计入 `skipped`；始终满足
`total = succeeded + failed + skipped`。取消的当前项若已进入处理，会计入 `failed`。

| 退出码 | 含义 |
|---:|---|
| 0 | 全部成功 |
| 2 | 参数错误、输入为空、超过数量上限或输出路径冲突 |
| 3 | 私钥语法错误 |
| 4 | 单文件目标已存在 |
| 5 | 启动阶段或单文件的文件/权限错误 |
| 6 | 启动阶段重复私钥，或单文件格式/认证失败 |
| 7 | 批量处理完成，但至少一个文件失败；细节见 results |
| 130 | 操作取消 |

批量中每文件的 `code` 可为 `OK`、`DESTINATION_EXISTS`、`IO_ERROR`、
`INVALID_ENCRYPTED_FILE`、`DECRYPTION_FAILED` 或 `CANCELED`。参数错误为
`INVALID_ARGUMENTS`，私钥语法错误为 `INVALID_KEY`，批次全部成功为 `OK`。
agent 应同时检查进程退出码和 `ok`，并单独处理每个失败结果。

私钥只以受限文件路径传入；不要把私钥字符串放进参数、环境变量、日志或 JSON。
Linux 恢复进程必须能读取私钥和写入明文，请在用户授权的可信恢复环境运行。
日常云端加密备份任务仍只需要公钥，不为例行校验上传私钥。
