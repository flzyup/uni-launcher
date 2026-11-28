# 项目操作约定

> 模拟器相关（基准镜像、端口、实测要求）统一看工作区根规则 `../AGENTS.md` §1；
> UNI 的任何修改都必须在领克 AAOS 820A（API 28）模拟器里实测通过才算完成。

- UNI 桌面的 OTA 更新检查 API 使用 `https://ota.i4o.xyz`。
- `share-ota.circleai.tech` 是 APK 下载域名，不是更新检查 API。当前服务签发该域名的 HTTP 下载链接；构建时必须保留对应的下载域名及 HTTP 白名单，下载内容仍需校验大小和 SHA-256。
- 用户未明确允许时不要推送 Git 远程。

## Engram 项目记忆

- `.engram/config.json` 将本仓库固定归属为 `uni-launcher`，沿用已有记忆；不要另建 `lynk-launcher` 同义项目。
- 开始任务、跨客户端接手或恢复上下文时，先调用 `mem_context(project="uni-launcher")`，再按当前任务调用 `mem_search`；读取历史时区分已验证结果、历史状态与待验收事项。
- 新增长期结论前先搜索同一主题并读取已有记录；同一主题使用 `mem_update`，新主题使用 `mem_save`，内容按 What / Why / Where / Learned 组织。仅保存必要结论，不写入私钥、密码、访问令牌或用户数据。
- 重要阶段结束或交接前调用 `mem_session_summary`，按 Goal / Instructions / Discoveries / Accomplished / Next Steps / Relevant Files 总结；压缩后先保存压缩摘要，再读取项目上下文继续。
- `uni-launcher-ota` 是独立仓库，记忆按它自己的项目归属读取和写入，不混入桌面客户端的记录。项目配置不代表授权同步云端、提交或推送。
