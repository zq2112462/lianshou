# c-drive-space-migrator — Windows 腾C盘安全迁移技能

把软件的数据目录安全地从 C 盘搬到其他盘，用来腾出 C 盘空间。

适用于「数据目录被运行中的软件锁定、且目录一旦消失软件就判定成全新安装」的场景：微信、QQ、游戏客户端、各类国产客户端软件等。本技能是一个 [千问（Qwen）AI 助手](https://chat.qwen.ai) 的可导入技能包，导入后在千问里说"帮我腾出C盘空间""把某软件数据搬到D盘"即会自动触发。

## 为什么需要它

常见的"移动目录 → 原路径建链接"直搬脚本有一个致命问题：**无法原子完成**。数据被移走后，软件恰好启动，原路径被占住、链接建不上，就形成半截状态——软件看不到数据，判定为首次安装，于是掉登录、清空本地记录，用户视角等同于数据丢失。

本技能改用六个阶段的安全流程，任何一步失败都能自动回到原状：

| 阶段 | 动作 | 失败时 |
|---|---|---|
| 1 | 等待软件完全退出（可选轮询） | 拒绝执行，源目录不动 |
| 2 | 预检：目标盘剩余空间 ≥ 2 倍占用、源目录不是链接 | 拒绝执行，源目录不动 |
| 3 | robocopy **复制**（源保持原位） | 删除目标副本，源目录不动 |
| 4 | 三重校验：文件数 + 总字节 + 抽样 SHA256 | 删除目标副本，源目录不动 |
| 5 | 改名保留 `.old-*` 原件 → 建 junction → 穿透读写验证 | **自动回滚**：删链接、原件改回原名 |
| 6 | 写完成标记，原件保留待人工确认后再回收 | — |

另有防重复运行锁与完成标记，避免误双击两次造成日志互相覆盖、状态不可信。

## 文件结构

```
c-drive-space-migrator/
├── SKILL.md                      技能主文档：触发条件 + 七步流程 + 红线
├── scripts/
│   ├── safe_migrate.ps1          核心迁移（复制→校验→改名建链→失败回滚）
│   ├── verify_migrate.ps1        迁移后只读核验（链接状态/文件数/穿透读取）
│   └── recycle_paths.ps1         原件送回收站（拒绝删除 junction，防误伤数据）
└── references/
    ├── qianwen-case-study.md     真实事故复盘：时间线与根因链
    └── windows-pitfalls.md       Windows 执行层踩坑备忘
```

## 直接手动使用（不装进千问也可以）

三个脚本都是独立的 PowerShell 脚本，纯 ASCII 编写，在任意中文 Windows（PowerShell 5.1 及以上）上不会有编码问题。

准备一个映射文件 `map.txt`，每行一对「源目录|目标目录」，`#` 开头为注释：

```
C:\Users\you\AppData\Local\SomeApp|D:\AppData\SomeApp
```

然后执行：

```powershell
# 迁移（软件需先退出；-Wait 会等进程名退出后自动继续）
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\safe_migrate.ps1 `
  -MapFile .\map.txt -WorkDir .\work -AppName someapp -Wait

# 迁移后核验（只读）
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify_migrate.ps1 -MapFile .\map.txt

# 确认几天都正常后，把 .old-* 原件送回收站（可找回，非永久删除）
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\recycle_paths.ps1 -ListFile .\old_list.txt
```

⚠️ 关键注意：

- **送回收站 ≠ 释放空间**。跨盘时 C 盘目录送进回收站仍占 C 盘，必须清空回收站才真正释放；清空是永久删除，请自行确认后再做。
- **长期保留链接**。迁移后 C 盘那个原路径是目录链接（junction），删掉它就等于让软件再也找不到数据。
- 脚本不会永久删除任何用户数据，也不会替你清空回收站。

## 安装进千问

clone 或下载本仓库后，在自己的千问里说：

> 导入本地技能目录，路径是 <本仓库目录的绝对路径>

导入时会自动生成安装标识，仓库内的文件无需修改。

## 许可

MIT

---

## c-drive-space-migrator (English)

A Qwen AI-assistant skill that safely relocates an application's data directory off `C:` to free up space, using a copy → verify → rename-keep → junction → verify pipeline with automatic rollback. Designed for apps that lock their data directory while running and treat a missing data directory as a fresh install (logging you out and wiping local history). The three PowerShell scripts are plain ASCII, depend on nothing, and can be run standalone. See `SKILL.md` for the full procedure and `references/` for a real incident post-mortem.
