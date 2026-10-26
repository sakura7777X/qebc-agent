# QENC Public 1.0.0 — 构建与验证记录

交付日期：2026-10-27（用户时区）。项目目录 `/workspace/qenc-public`。
原 `/workspace/qenc` 参考源码未修改。本项目为独立 Go 工程。

## GitHub 发布补测

发布仓库：https://github.com/sakura7777X/qebc-agent（保持原私有可见性）。
[原生 CI 记录](https://github.com/sakura7777X/qebc-agent/actions/runs/40383944457)：Ubuntu 24.04 与 Windows Server 2022 均完成 vet、
完整核心/格式/文件系统测试及四程序构建；Ubuntu 另完成 race 和大文件测试。
Windows 原生 NTFS 的受保护 ACL、密钥生成、原子发布及解密文件操作已通过。
这补上了先前 Wine 无法验证的核心文件 API，不等于 Windows 10/11 桌面 GUI、高 DPI 验收。

CI 曾发现 Windows checkout 自动 CRLF 转换破坏规范文本向量比对，已加入 .gitattributes：
规范文本固定 LF，.qage/.bin 等明确二进制。未改变密码格式、指纹计算或认证策略。
下面保留最初云端验证的边界与历史证据；最新原生测试状态以本节和 CI 记录为准。

## 目标与构建

- Linux x86_64，面向 Ubuntu 24.04 LTS / AMD EPYC，包括用户给出的 Linux 7.0.0-39 目标。
  CGO_ENABLED=0、GOAMD64=v1，ELF 检查无动态 PT_INTERP，不依赖 glibc 或外部 Go runtime。
  Ubuntu 24.04 容器中实际运行静态 CLI、配置/agent 测试和磁盘满场景。容器共享云主机
  内核，未声称在用户指定的 kernel build 或具体 EPYC 服务器上实测。
- Windows 10/11 x64：三个真实 PE32+ 可执行文件，两个 GUI subsystem、一个 console
  subsystem，嵌入 common-controls、DPI、OS 和 long-path manifest。无需浏览器/WebView/Go。
  当前完成交叉编译、Windows vet、Wine 密码核心与窗口启动验证，未完成原生 Windows 验收。
- Go 1.27.3；官方 age v1.3.2、filippo.io/hpke v0.4.0、x/crypto v0.56.0、x/sys v0.49.0。
  Walk/Win 与 rsrc 工具版本固定在 go.mod/go.sum，完整 vendor 随源码交付。
- 已在 Ubuntu 24.04 容器中以网络禁用、GOCACHE/GOMODCACHE 空缓存，从源码和 vendor
  完成全部四个发布程序的离线重建。构建脚本禁用自动工具链下载及 Go 工具遥测。
- gofmt 检查、Linux/Windows go vet、Linux race 检查通过。无项目未解决编译 warning。

## 测试与协议证据

- 完整 Linux 测试：**109 个叶子测试用例通过，0 失败**，包括 100 MiB 和 1 GiB。
  两项需要 root 的所有权测试在普通账号测试中跳过，随后在 Ubuntu 容器中补测通过。
  Go JSON 记录含 124 个通过事件（包含父测试），不将它们当作独立用例重复计数。
- AB、AC、BC、三钥、输入顺序互换成功；零钥、单钥、重复钥、外来钥、混合不足正确密钥失败。
  单钥测试额外直接尝试两层容器，验证并非只靠 API 数量检查拦住单钥。
- 最小 PoC：主文件密钥 16 bytes，内层完整 age 容器 1818 bytes，外层 3477 bytes。
  完整 age.Encrypt 嵌套成功；没有把大 blob 当成外层 Wrap 的文件密钥。
- header MAC 修改、跨文件替换 AB body、删除三个包装中的任意一个、内层 file ID / 指纹 /
  pair 不匹配均失败，不创建/遗留明文输出。上下文测试包含重新生成有效嵌套认证和有效主
  header MAC、但内层上下文错误的情况。保留完整 header 认证，不容忍缺失包装。
- payload 修改、截断、尾附垃圾、记录删除/插入/重排失败；正常失败/取消清理临时文件，
  拒绝覆盖及发布竞态、保持源文件内容、空文件、分块边界和任意二进制还原测试通过。
- 明确定义 .qpub/.qkey、规范化公钥字符串指纹与 keyset 指纹、固定 pair/context、原始
  bytes 嵌套、age 标准无 padding Base64、64 字符行边界和各项长度上限。
  独立测试公式验证 Base64 0/1/2/3/47/48/49/95/96/97/16384 bytes 边界。
- 冻结的公开测试向量在 Linux 与 Windows 二进制密码核心中经三种组合解密并逐字节核对；
  Windows 验证相同公钥组指纹和 Base64 规则。它不是独立实现的密码学向量。
- Windows / Wine 核心选定测试含 58 个 PASS 事件，覆盖上述门限、PoC、替换/删除、上下文、
  指纹及编码；另通过 Windows extended path 转换测试。没有将 Wine 当作原生 Windows。
- 公钥缓存测试覆盖首次/重复导入、拒绝隐式替换、显式替换、0700/0600、所有权、软链接、
  硬链接、FIFO、并发锁和 JSON/退出码。Ubuntu 真实 1 MiB tmpfs 写满测试返回 IO_ERROR/5，
  无最终文件/临时残留，源文件保留。FIFO 输入不会阻塞 agent。
- 短时 fuzz：加密容器、结构化 stanza/context、公私钥解析均完成预算，无崩溃发现；
  不是长期 fuzz 或完整安全证明。明细随源码 docs/validation 交付。

## 性能实测

一次 100 MiB 单独进程基准（Linux 发布加密器、相同源码的 Linux 核心恢复 CLI）：

- 加密：0.3268 s，305.96 MiB/s。
- Linux 核心恢复：0.4541 s，220.21 MiB/s。
- 两个子进程的最高常驻内存：11776 KiB；字节核对成功。
- 单独的 100 MiB + 1 GiB 生成/加密/恢复/哈希验证用时 8.69 s，测试进程峰值 13332 KiB。

这是共享云端环境的一次测量，受磁盘、缓存、CPU 调度影响，不是用户 EPYC 的保证速度；
也不将 Linux 核心恢复速度当作 Windows 原生速度。

## 依赖扫描与审查

Linux 与 Windows govulncheck：可达符号 0 漏洞，导入包 0 漏洞。扫描曾发现 x/crypto
模块内 SSH 通道 DoS 的版本提示，已升级至 v0.56.0。仍有模块级提示 GO-2026-5932：
OpenPGP 包不受维护；应用不导入、不调用，vendor 中也不包含该包。不声称整个上游模块
没有任何历史漏洞。日志随源码保留。

自写密码代码不实现 primitive，不含 unsafe。Windows 系统文件权限代码有一处 unsafe.Sizeof，
仅取得 SecurityAttributes 的结构大小；依赖内部使用系统 FFI/unsafe。主要 byte 缓冲 clear，
Go/依赖/字符串瞬时秘密副本不能保证全部擦除。无应用联网、遥测、自动更新或敏感日志。
源码保留第三方原始许可；具体审查见 docs/SECURITY_REVIEW.md。

## 未解决的平台验证边界

**Windows 10/11 桌面 GUI 尚未实测；原生 Windows Server 2022 核心/文件权限/发布测试已补测通过。**
Wine 9/11 不保留 SE_DACL_PROTECTED，回读 ACL control=0x8004；程序要求保护标志 0x1000，
连显式 SetSecurityInfo 后也无法确认。因此 Windows 完整文件系统测试在 Wine 中不能通过，
生成器/解密器在该环境会拒绝写入。没有为让兼容层“通过”而降低发布程序权限要求，
没有测试绕过开关。Windows 原生 NTFS 行为仍需按 docs/WINDOWS_ACCEPTANCE.md 验收。

两个 GUI 已在 Wine 启动，验证中文界面（Wine 配置系统字体替代）及 manifest；没有把
窗口出现当成完整恢复流程成功。150%/200% DPI、原生文件选择、取消/关闭生命周期和
长路径文件操作仍待真实 Windows 验证。Windows 程序为未签名 portable 构建。

## 格式与安全边界

.qage 外层沿用 age v1，新增 qenc-2of3-v1 收件人扩展；普通 age CLI 不支持此自定义类型。
公钥加密不认证发送者，需要可信的独立哈希清单或已验证签名的 Git 历史保证备份真实性。
init --replace 只影响将来加密，必须保留所有历史密钥组中至少两把私钥，或验证后另存重加密。

这是新门限组合的工程实现与测试结果，仍需独立人工安全审查，不是正式密码学审计。
源码 ZIP、Git bundle 和校验文件应保存到本地；工作区链接不作为永久托管。
