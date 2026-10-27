# QENC Public 1.1.0 — Linux 批量解密

日期：2026-10-28（用户时区）。协议和依赖版本不变，兼容 1.0.0 的密钥与密文。

## 交付与变更

- 新增 Linux x86_64 静态 `qenc-decrypt-cli`，与现有加密器一起放在 Linux 包中。
- CLI 支持重复 `--input`，或 `--input-dir` 配合 `--recursive`；后者保留目录结构。
  两到三把私钥每次加载一次，payload 逐个流式处理，JSON 汇总每个文件结果。
- 保持旧单文件 CLI 参数、JSON 与退出码。新增批量部分失败退出码 7，取消为 130。
- 预检输入重复和输出路径冲突；拒绝覆盖，单文件失败继续，取消保留已完成文件。
- 缺失输出目录使用平台的私有目录创建机制：Linux 0700，Windows 受保护 DACL。
  Linux 临时及最终明文保持 0600。只解密，不自动解压归档。
- Windows CLI 同步支持批量；两个 Windows GUI 功能不变。构建和打包脚本交付五个程序，
  源码 ZIP 含完整 vendor，另交付 Git bundle 和 SHA-256 校验清单。
- 没有新增密码算法、依赖、网络、遥测或 unsafe。未修改门限包装和 payload 认证代码。

参数与完整 JSON/退出码规则见 [LINUX_DECRYPT.md](LINUX_DECRYPT.md)。

## 本地验证

- gofmt、Linux go vet、Windows 交叉 go vet、五程序 release 构建通过。
- `QENC_LARGE_TEST=1 go test -mod=vendor -count=1 -json ./...`：
  **130 个叶子测试通过，0 失败**。普通账号下两个需要 root 的旧缓存所有权用例跳过；
  历史版本已在 Ubuntu 容器以 root 验证这些用例，本次未将跳过项算作通过。
- `go test -mod=vendor -race ./...` 通过。
- 新批量测试覆盖 AB/AC/BC/三钥、中文/空格路径、递归同名文件保留目录、顶层扫描、
  坏密文/缺失输入/已有输出后继续、重复输入/输出冲突预拒绝、重复私钥、取消、单文件
  旧接口和命名兼容、单 JSON 输出、Linux 权限及软链接拒绝。
- 直接运行新发布程序，在同一次批量中解密 100 MiB + 1 GiB，SHA-256 全部一致。
  一次实测耗时 2.535 秒，解密子进程峰值 RSS **13,560 KiB**（约 13.2 MiB）。
  `wait4` 记录子进程资源使用；这是当前共享环境单次测量，不保证目标服务器速度。
- 真实 SIGTERM：已完成 1 个文件保留；当前 1 个文件取消且无明文/临时残留；
  后续 1 个跳过；JSON 为 CANCELED，退出 130。
- ELF 检查为静态 x86_64，无 PT_INTERP，构建 CGO_ENABLED=0 / GOAMD64=v1。

证据：[测试汇总](validation/tests-1.1.0.json)、[大文件/信号实测](validation/linux-batch-1.1.0.json)。

## 平台边界

当前本地实测内核为 Linux 6.18.55。发布目标是 Ubuntu 24.04 LTS x86_64，兼容设计覆盖
用户给出的 Ubuntu 24.04.5 / Linux 7.0.0-39 / AMD EPYC；没有在该具体内核 build 或
用户服务器上实测，不将静态构建等同于该机器已验收。

[功能提交的原生 CI](https://github.com/sakura7777X/qebc-agent/actions/runs/40588666790)
已通过：Ubuntu 24.04 完成 vet、完整测试、race、大文件和五程序构建；原生 Windows
Server 2022 完成 vet、完整核心/批量/权限测试和五程序构建。
详见 [CI 结果记录](validation/github-ci-1.1.0.json)。随后仅更新文档和 CI Action 固定版本，
消除旧 Node 20 Action 的弃用提示；不改变已验证的运行时代码。
Windows 10/11 GUI、高 DPI 真机验收仍沿用原有边界；本次不声称已完成该验收。
历史完整协议、安全审查及平台验证记录保留于 [BUILD_REPORT.md](../BUILD_REPORT.md)。

应用不负责文件传输。密文必须按二进制传输，上传后回读 SHA-256；聊天附件封套和验收
流程见 [AGENT_BACKUP.md](AGENT_BACKUP.md)。日常备份 agent 仍只需公钥；只有用户授权的
恢复环境才需要读取私钥。不要使用源码中公开的测试私钥备份真实数据。
