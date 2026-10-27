# QENC Public 1.1.0

公钥加密、三把私钥任意两把解密，不需要 PIN。采用官方 age 的
ML-KEM-768 + X25519 混合公钥封装和 age 流式认证加密。

## 下载与验证状态

[发布下载](https://github.com/sakura7777X/qebc-agent/releases/tag/v1.1.0) ·
[CI 运行记录](https://github.com/sakura7777X/qebc-agent/actions) ·
[本次构建报告](docs/RELEASE_1.1.0.md) · [历史构建报告](BUILD_REPORT.md) · [协议规范](docs/FORMAT.md)

每日备份与聊天附件交付见 [agent 备份与传输校验](docs/AGENT_BACKUP.md)：
按二进制上传，分别回读 GitHub/Drive 原件并核对 SHA-256；聊天下载可另包传输 ZIP。

Release 包含 Linux 静态程序、Windows 窗口生成器/解密器及命令行恢复版、完整源码与
vendor、Git bundle、SHA256SUMS.txt。公钥/私钥必须由你自行生成；源码 testdata 中的
私钥是公开测试夹具，绝不能用于真实数据。

当前发布保留 Windows 验收提示：云端 Windows 构建已完成，Wine 不满足受保护 ACL 检查；
Ubuntu 24.04 和原生 Windows Server 2022 CI 的测试与构建已通过；
这不代表 Windows 10/11 GUI、高 DPI 真机验收。
发布说明和 CI 记录如实列出已完成与未完成的验证。

## Windows 10/11 x64

双击 `qenc-keygen.exe`，选择本地保存目录并生成。一套密钥包含：

- `public.qpub`：三个公钥组成的公开文件，可交给 Linux agent。
- 三个 `<公钥指纹>.qkey`：三个独立私钥文件；任意两个可以解密。请将私钥分开保管并离线备份。

双击 `qenc-decrypt.exe`，选择 `.qage` 密文、两份不同的私钥及已存在的输出目录。
解密器也接受三份私钥。已有同名目标时拒绝覆盖，失败不发布部分明文。
三个 Windows 程序均为 portable x64，无需安装 Go、浏览器或 WebView。

命令行恢复入口（与窗口版共用同一核心）：

```powershell
.\qenc-decrypt-cli.exe --input "D:\backup.zip.qage" `
  --key "E:\private\<第一把指纹>.qkey" `
  --key "F:\private\<第二把指纹>.qkey" `
  --output "D:\Restore\backup.zip" --json
```

生成的私钥目录和解密临时文件使用仅当前用户和 SYSTEM 可访问的保护 DACL。
需要支持持久 ACL 的文件系统（建议本地 NTFS）；无法确认权限保护时拒绝写入。
跨盘复制、导出和备份后的权限由目标位置决定。完整操作验证边界见 BUILD_REPORT.md。

## Linux x86_64 / Ubuntu 24.04 LTS / AMD EPYC

`qenc-encrypt` 是静态独立 ELF，通用 x86_64 指令集，运行不依赖 glibc 或 Go。
上传可执行文件和 public.qpub 即可；云端不需要任何私钥。

```sh
chmod 700 ./qenc-encrypt
# 只配置一次。程序自动创建 0700 目录并将公钥保存为 0600。
./qenc-encrypt init --public-key ./public.qpub --json
# agent 后续每次直接执行，无需重复传公钥路径。
./qenc-encrypt encrypt --input ./backup.zip --json
./qenc-encrypt status --json
```

默认缓存：`${XDG_CONFIG_HOME}/qenc/public.qpub`，未设置 XDG_CONFIG_HOME 时为
`~/.config/qenc/public.qpub`。每个运行账号有自己的配置；服务账号或容器使用
`--config-dir /绝对路径/持久目录`（放在子命令之后）。目录和公钥检查所有权、权限与符号链接。
公钥虽然不是秘密，仍按要求采用 0600；它不能防止同账号或 root 替换公钥。

首次也可运行 `encrypt --input FILE --public-key ./public.qpub` 自动保存公钥。
后续省略 --public-key。已有不同公钥时拒绝静默替换。输出默认 `FILE.qage`，
可以用 `--output PATH` 指定目标；父目录须存在。只处理常规文件，不递归打包目录。

Linux 恢复使用新增的静态程序 `qenc-decrypt-cli`，支持多个文件或目录批量解密，
兼容 1.0.0 的密文及密钥。Windows 命令行恢复版也获得相同批量接口；GUI 使用方式不变。

```sh
chmod 700 ./qenc-decrypt-cli
./qenc-decrypt-cli --input-dir ./backups --recursive \
  --key /安全目录/A.qkey --key /安全目录/B.qkey \
  --output-dir ./restored --json
```

顺序逐个解密，保留扫描目录的相对结构，自动创建缺失输出目录，拒绝覆盖已有文件。
单文件失败后继续其余文件；全部成功退出 0，批量中有失败退出 7，取消退出 130。
详细参数、JSON 结构和权限规则见 [Linux 批量解密说明](docs/LINUX_DECRYPT.md)。

## agent 返回值

`--json` 输出单个 JSON 对象：`ok`、`code`、`output`、`keyset_fingerprint`，错误时另有
`message`。正常执行不交互、不提示确认；JSON 模式无进度输出干扰 stdout。

| 退出码 | 含义 |
|---:|---|
| 0 | 成功 |
| 2 | 参数错误 |
| 3 | 公钥配置或私钥语法错误 |
| 4 | 目标已存在 |
| 5 | 文件/权限/存储操作失败 |
| 6 | 解密认证或密文格式失败（恢复 CLI） |
| 7 | 批量解密已完成，但至少一个文件失败 |
| 130 | 用户取消或 SIGINT/SIGTERM |

同一公钥重复 init 成功，不同公钥必须显式执行：

```sh
./qenc-encrypt init --public-key ./new-public.qpub --replace --json
```

**更换公钥只影响今后加密。旧备份仍须对应旧私钥。** 按公钥组指纹标记离线私钥备份，
每个历史组至少保留两份正确私钥；不要在轮换后删除旧私钥。若要退役旧组，先恢复并核验
旧备份，再用新组另存重加密文件，验证完成后再决定原件的保留策略。工具不自动删除原件。

## 格式与安全边界

`.qage` 是 age v1 容器，加上本项目的 `qenc-2of3-v1` 收件人扩展。
三个包装分别是完整 age 容器的双层嵌套。大文件只流式加密一次，不随文件大小增长内存。
普通 age 命令不能直接解密；与旧 QENC 对称密钥格式不兼容。
密文必须按二进制保存；其他 Git 备份仓库也应设置 `.gitattributes` 的 `*.qage binary`，
防止 checkout 换行转换破坏认证。当前源码仓库已固定文本 LF 和密文二进制属性。
公钥、私钥、规范化指纹、原始 bytes/Base64、边界和上限均在 docs/FORMAT.md 固定。

公钥加密不认证发送者。任何拿到公钥的人都能制作包含假内容的新有效密文。
恢复时应另行核对来自可信渠道的哈希清单或已验证签名的 Git 历史；若攻击者能同时替换
密文和同仓库的普通哈希清单，仅校验该清单不够。程序不内置签名系统，也不上传数据。

整个 payload 认证完成后才发布结果。header/context 错误在创建明文临时文件之前拒绝；
payload 后段失败时，之前通过分块认证的数据可能已写入受保护临时文件，正常失败会删除。
强制终止、断电或系统拒绝删除可能留下临时文件；不承诺磁盘安全擦除或抵御已入侵的系统。

没有应用联网、遥测、自动更新或敏感日志。私钥不显示、不主动复制剪贴板。
Go 主要显式秘密 byte 缓冲区尽量及时 clear，但运行时、字符串及依赖的瞬时副本不能保证
全部擦除。此新门限组合仍需独立安全审查；测试通过不等于正式密码学审计。

## 从源码构建（Go 1.27.3+）

已附 go.mod、go.sum 和 vendor。标准构建离线使用 vendor，不自动下载工具链。

```sh
./scripts/build.sh
./scripts/verify.sh
```

Windows 上可运行 `powershell -ExecutionPolicy Bypass -File scripts/build.ps1`。
第三方代码与许可证见 vendor 和 THIRD_PARTY_LICENSES.txt。GUI 使用 Walk/Win。
交付源码 ZIP 与 Git bundle 均应下载保存；工作区文件链接不是永久备份。
