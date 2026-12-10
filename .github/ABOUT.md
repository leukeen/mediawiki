# `.github` 目录说明

> 本文件刻意不叫 README.md。GitHub 的仓库首页 README 查找顺序是 `.github/` → 根目录 → `docs/`，
> 若命名为 README.md 会顶掉根目录真正的 README，故改名为 ABOUT.md。

本目录内的 issue 表单、PR 模板、自动指派工作流与 Copilot 指令，**改编自**
[TopRealm/MediaWiki](https://github.com/TopRealm/MediaWiki) 的 `.github` 目录
（分支 `1.47-ysarchives`），沿用其 GPL-2.0-or-later 许可使用，非原创设计。

## 本站做了哪些适配

- 负责人、审核人：原项目的三位维护者 → `04fromLF`、`MCheping8108`
- 仓库链接：`TopRealm/MediaWiki` → `leukeen/mediawiki`
- 站点名称与域名：原有兽档案馆 / youshou.wiki → 晽方手册 Wiki / wiki.leukeen.com
- 密钥路径：原 `YsArchives-Settings/*.php` → 本站 `/www/wwwroot/mw-utils/*.php`

## 本站移除了哪些

- 上游项目自有的已归档仓库清单（与本仓库无关）
- 本地无法执行的测试命令（phpunit / phan / jest，依赖不全）

## 文件一览

| 文件 | 用途 |
|---|---|
| `ISSUE_TEMPLATE/bug_report.yml` | 缺陷上报表单 |
| `ISSUE_TEMPLATE/documentation.yml` | 文档问题表单 |
| `ISSUE_TEMPLATE/feature_request.yml` | 功能请求表单 |
| `ISSUE_TEMPLATE/question.yml` | 使用咨询表单 |
| `ISSUE_TEMPLATE/config.yml` | 关闭空白 issue，提供安全报告 / 讨论区 / 官方文档入口 |
| `pull_request_template.md` | 开 PR 时自动填入的骨架 |
| `auto_asign_configs.yml` | 自动指派的审核人名单 |
| `workflows/auto-assign-pr.yml` | PR 创建或更新时自动加审核人 |
| `copilot-instructions.md` | 给 AI 代理的仓库级规则 |