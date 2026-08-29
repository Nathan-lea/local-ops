# 本地项目托管到 Gitea 标准操作文档

> **状态**: 已执行
> **创建日期**: 2026-07-14
> **适用场景**: 将任意本地项目提交并托管到本机 Gitea（`http://localhost/gitea`）进行版本管理与备份

## 目标

把一个本地项目接入本机 Gitea，形成可长期维护的远程仓库，实现：

- 版本历史留存与备份
- 免交互（免密）的日常 `push` / `pull`
- 标准化、可复用的接入流程

## 前置条件

- [ ] 本机 Gitea 已运行且可访问：`http://localhost/gitea`
- [ ] 拥有 Gitea 账号（示例：`admin`）
- [ ] 已在 Gitea 生成 **Access Token**（Settings → Applications → Generate New Token，勾选 `repo` 权限）
- [ ] 本地已安装 `git`
- [ ] 本地项目已 `git init` 并至少有一次提交

## 影响范围

- git 远程配置（项目级 `.git/config`）
- 全局 `~/.gitconfig`（credential.helper）
- `~/.git-credentials`（明文存储 token，权限需 600）
- 本地默认分支名（如从 `master` 统一为 `main`）

## 实施步骤

### 1. 在 Gitea 创建远程仓库

在 Gitea Web 界面新建仓库（示例 `admin/local-ops`）。

- 若勾选「使用 README 初始化」→ 仓库非空，需走步骤 4 的合并流程。
- 若创建空仓库 → 可跳过步骤 4，直接 push。

记下默认分支名（Gitea 默认 `main`）。

### 2. 关联远程地址

```bash
cd <项目目录>
git remote add origin http://localhost/gitea/<用户名>/<仓库名>.git
git remote -v   # 验证
```

验证方法：`git remote -v` 输出 origin 的 fetch/push 地址。

### 3. 统一本地分支名（可选但推荐）

本地若为 `master` 而远端为 `main`，统一为 `main`：

```bash
git branch -m master main
```

验证方法：`git branch --show-current` 显示 `main`。

### 4. 合并远端初始化提交（仅当远端非空时）

远端已有 README 等初始化提交，本地与远端历史不相关，需允许合并：

```bash
git fetch origin main
git merge origin/main --allow-unrelated-histories
# 如有冲突：手动解决后 git add . && git commit
```

验证方法：`git log --oneline` 同时包含本地提交与远端初始化提交。

### 5. 配置持久免密

```bash
git config --global credential.helper store
```

> 说明：`store` 将凭据明文写入 `~/.git-credentials`，适用于**本机私有环境**。
> 共享机器建议改用 `git-credential-libsecret`（系统密钥环加密存储）。

### 6. 首次推送并建立上游跟踪

```bash
git push -u origin main
# 首次会提示输入：
#   Username: admin
#   Password: <粘贴 Access Token，非登录密码>
```

成功后 token 自动写入 `~/.git-credentials`，后续免输入。

### 7. 加固凭据文件权限

```bash
chmod 600 ~/.git-credentials
```

## 验证清单

- [ ] `git ls-remote origin` 与本地 `git rev-parse main` 指向同一 commit
- [ ] `git status -sb` 首行显示 `## main...origin/main`
- [ ] `ls -l ~/.git-credentials` 权限为 `-rw-------`（600）
- [ ] 再次执行任意 `git push` 无需输入账号密码

```bash
# 一键验证
git rev-parse main
git rev-parse origin/main
git status -sb | head -1
ls -l ~/.git-credentials
```

## 日常使用

```bash
git add <文件>
git commit -m "type(scope): 描述"    # 遵循约定式提交
git push                              # 免密推送
git pull                             # 拉取远端更新
```

## 回滚方案

```bash
# 解除远程关联
git remote remove origin

# 关闭免密并清除凭据
git config --global --unset credential.helper
rm -f ~/.git-credentials

# 分支名还原（如需）
git branch -m main master
```

## 备注

- **Access Token vs 密码**：Gitea 推荐用 token 而非登录密码进行 git 操作；token 可随时在 Web 端吊销。
- **仓库可见性**：建议设为 private，避免源码/配置外泄。
- **敏感文件**：确保 `.env`、密钥等已加入 `.gitignore`，切勿提交。
- **credential 叠加缓存**（可选）：`git config --global --add credential.helper 'cache --timeout=3600'` 可在 store 基础上再加内存缓存。
- 本项目实际接入记录见 `ops-log/2026-07-14_gitea-remote-setup.md`。
