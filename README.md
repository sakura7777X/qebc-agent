# QENC 1.3.1

公钥加密、三把私钥任意两把解密，不需要 PIN。采用官方 age 的
ML-KEM-768 + X25519 混合公钥封装和 age 流式认证加密。

拖进去就加密，再拖进去就解密。Windows、Mac、iPhone 三个窗口版，外加 Linux 命令行。

<p><img src="docs/images/windows-home.png" width="420" alt="Windows 首页"> <img src="docs/images/windows-keys.png" width="420" alt="Windows 密钥页"></p>

## 下载

到[发布页](https://github.com/sakura7777X/qebc-agent/releases/latest)按设备选一个：

| 设备 | 文件 | 说明 |
|---|---|---|
| Windows 10 / 11 | `QENC-Windows-1.3.1.exe` | 双击就用，不用安装。加密、解密、生成密钥都在这一个程序里 |
| Mac（macOS 15 起） | `QENC-macOS-1.3.1.zip` | Intel 和 Apple 芯片通用。没有经过 Apple 公证，第一次打开见下文 |
| iPhone / iPad（16.5 起） | `QENC-iPhone-1.3.1.ipa` | 用巨魔（TrollStore）安装，会直接替换旧版并保留里面的密钥 |
| Linux x86_64 | `qenc-encrypt`、`qenc-decrypt-cli` | 和 1.1.0 完全相同的文件 |

加密格式从 1.0.0 起没有变过，各版本、各平台做的文件都能互相解开。
版本说明见 [1.3.1](docs/RELEASE_1.3.1.md)、[1.3.0](docs/RELEASE_1.3.0.md)，格式见[协议规范](docs/FORMAT.md)，历史记录见[构建报告](BUILD_REPORT.md)。

## 怎么用（Windows、Mac、iPhone 相同）

1. 第一次打开，点「生成新密钥」；已经有密钥就把密钥文件拖进来。
2. 把文件拖进窗口：普通文件自动加密成 `.qage`，`.qage` 自动解密。
3. 也可以点窗口选文件，或复制文件、复制路径后粘贴进来（Ctrl+V / ⌘V）。整个文件夹也行。

- 成品存在哪：Windows 默认在程序旁边，Mac 默认在源文件旁边，iPhone 在「文件」App 的 QENC 文件夹。设置里都能改。
- 同名文件从不覆盖，会另起名字，比如「报告 (2).txt」。原文件不会改动。
- 解密需要三把私钥里的任意两把。缺密钥时会告诉你差几把，补上后自动接着做。
- 程序只记住密钥文件在哪，从不保存私钥内容。设置里可以关掉。
  例外：在 iPhone 上从别的 App 拖进来的私钥只是临时副本，会存进 QENC 文件夹，免得下次找不到。
- **三把私钥请分开备份。丢了两把，文件就再也解不开。**

一套密钥包含 `public.qpub`（公钥，可以交给 Linux agent）和三个 `<编号>.qkey`（私钥）。

Mac 第一次打开被拦住时：到「系统设置 › 隐私与安全性」，在最下面点「仍要打开」。

## Windows 命令行

`qenc-decrypt-cli.exe` 与窗口版共用同一核心：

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
兼容 1.0.0 的密文及密钥。Windows 命令行恢复版也获得相同批量接口。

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

上面两条编译和检查命令行工具。窗口版：

```sh
# Windows 程序（在 Windows 的 Git Bash 里编译，需要新版 mingw-w64 的 gcc 和 Rust 的 x86_64-pc-windows-gnu 目标）
CC=gcc ./scripts/build-core.sh windows
cd desktop && cargo build --release --target x86_64-pc-windows-gnu
# Mac 和 iPhone（需要 Mac、Xcode 16 起和 Go）
./scripts/apple.sh core && open apple/QENC.xcodeproj
```

目录：`internal/` 加密核心，`cmd/qenc-core` 给各平台用的接口，`desktop/` Windows 界面，
`apple/` Mac 和 iPhone 界面，`design/` 图标（用代码画）。
第三方代码与许可证见 vendor 和 THIRD_PARTY_LICENSES.txt。窗口界面的第三方代码见
desktop/THIRD_PARTY_LICENSES.txt。
交付源码 ZIP 与 Git bundle 均应下载保存；工作区文件链接不是永久备份。
