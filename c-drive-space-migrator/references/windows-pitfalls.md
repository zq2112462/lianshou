# Windows 执行层踩坑备忘（迁盘场景专用）

## PowerShell 5.1（powershell.exe）

- **读脚本按 ANSI 码页**：UTF-8 无 BOM 脚本里的中文会被按本地码页（GBK 等）误读 → 报 `The string is missing the terminator`、`缺少 '}'` 等莫名解析错。**对策：脚本文件保持纯 ASCII**；需要匹配中文时用正则 Unicode 码点，如 `'\u77e5\u8bc6'`（"知识"）。
- **内联 `-Command` 里的 `$_`、引号会被 shell 引号处理吞掉**：稍复杂的多行逻辑一律写成 `.ps1` 文件再 `-File` 执行；bash 风格语法（`VAR=$()`、`&&`）直接报错。
- `[ordered]@{}` 混合 PSCustomObject 数组可能抛 `ArgumentException（参数类型不匹配）`（改 JSON 登记时踩过）→ 用普通 `@{}` + `@()` 数组拼接；改业务 JSON 前先在**临时副本上端到端演练**。

## robocopy

- 退出码 0-7 都是成功（1=有文件复制，0=无可复制，3=复制+多余项等），**≥8 才是失败**。
- 只增不覆盖模式：`/E /XC /XN /XO`（跳过已存在/更新/较旧）——恢复数据回写时的安全默认。
- `/L` 参数 = 只预演不写入，正式执行前先跑一遍预演确认待复制清单。
- 从类 Unix shell 调用时路径要用 Windows 形式（`D:\...`），msys 会把 `/E` 转成路径导致"无效参数"，需 `MSYS2_ARG_CONV_EXCL='*'` 或改用 PowerShell 调用。

## Junction（目录链接）

- 创建：`New-Item -ItemType Junction -Path <原路径> -Target <新位置>`（无需管理员，跨盘可用；区别于符号链接需权限）。
- 检测：`(Get-Item -Force).LinkType -eq 'Junction'`，或 Attributes 含 `ReparsePoint`。
- **删除链接用 `cmd /c rmdir "<路径>"`**——不加 /S /Q，否则会把目标数据连带删掉。删除脚本必须先拒绝 reparse 点。
- 验证链接健康：在目标端写标记文件、经链接路径读回（勿在源端写，软件刚退出时源目录可能仍被锁）。
- 链接被删 = 软件看数据目录消失 = 可能触发"新装"逻辑，提醒用户长期保留。

## 改名切换（rename-switch）

- 改名被占用时重试 5 次 ×2 秒仍失败 = 软件没退干净（托盘进程还在），让用户从托盘完全退出；**不要强杀进程、不要跳过改名**。
- 切换段任何一步失败 → 反向执行：`rmdir` 删链接、把 `.old-*` 改回原名。回滚后再报 FAILED。

## 回收站

- 送回收站（可找回）：`Microsoft.VisualBasic.FileIO.FileSystem::DeleteDirectory/DeleteFile` + `RecycleOption::SendToRecycleBin`。永久删除 `rm -rf`/`Remove-Item -Force` 一律禁止用于用户既有数据。
- `Clear-RecycleBin -DriveLetter C -Force` 对已空的盘可能报 `The system cannot find the path specified`——属已知小毛病，**用前后空闲空间差值核实是否真已释放**，不要盲目重试。
- 送回收站≠空间释放（尤其跨盘：C 盘目录送回收站仍占 C 盘）；只有清空才释放，且清空是永久删除，必须用户单独授权。
- 沙箱环境通常禁止写 `$Recycle.Bin`（ACL 保护），删除脚本可能需宿主执行审批。

## 进程与会话

- "等用户退出软件后自动继续"不能靠会话内后台进程——沙箱会在命令结束时回收子进程。正确做法：给用户一个双击的 .bat 入口，脚本自身带 `-Wait` 轮询 `Get-Process -Name <进程名>`。
- 迁移完成写 `MIGRATION_DONE.flag` + 运行期 `migration.lock`，二者配合实现"防重跑 + 防并发"；FAILED 后锁要清掉（脚本 finally 里做）。

## 时间线取证

- 判断目录是否被"重建"：对比 `CreationTime` 与 `LastWriteTime`（重建 = 创建时间晚于历史写入时间）。
- 多实例互相覆盖日志时，用各文件的 CreationTime 还原真实顺序（robocopy 落盘的目录 CreationTime 会揭示搬运时刻）。
