# Kimis iOS App Store 审核预检（只读）

工作流仅接受从 `Lakr233/Kimis` 的 `main` 手动发起的 `workflow_dispatch`。
Xcode Cloud 继续负责构建和上传。工作流不会关联构建、提交 App Review、发布版本或创建 GitHub
Release，也不处理 Mac 或 TestFlight；目前没有写入任务、送审参数或激活开关。

## 仓库所有者：保护环境与身份

1. 保护 `main` 并要求审核工作流及其脚本的变更。在 **GitHub → Lakr233/Kimis → Settings →
   Environments** 创建 `app-store-ios-production`，部署分支仅允许 `main`（不要允许标签），
   配置所需审核者并禁止自我审批（若计划支持）。确认仓库计划支持且规则已生效，否则不要配置凭据。
2. **不要把 `.p8` 私钥、团队密钥、未限制范围的 JWT 或任何其他写权限凭据添加到 GitHub。**
   如后续安排只读验收，可在 GitHub 之外由受控签发端使用仅有 Kimis 应用访问权限的个人 API 密钥
   签发短期 JWT；使用最小权限。Apple 文档确认 `Developer` 可查看构建，但本次未用生产密钥验证
   该角色能读完 Cloud、版本及关系端点；请先验证权限，不要为了跑通而盲目扩大。Apple 列出的
   [送审角色](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app)
   不包括 `Developer`。个人密钥使用 `sub: user`，没有 Issuer ID。
3. 签发端应只列出预检使用的确切 `GET /v1/...`（以及 Apple 匹配的查询参数），期限不超过
   20 分钟。直接在该 GitHub 环境的 **Environment secrets** 页面临时添加
   `ASC_READ_ONLY_BEARER_TOKEN`，仅填已签发的 JWT，及时审批预检并删除该临时 secret。不要在
   仓库或组织等更广的范围创建同名 secret 或复制该 token。
   如果还没有能精确限定请求的签发方式，先不要配置。切勿把 JWT、私钥或内容复制到聊天、代码、
   议题、PR、日志或构建工件；如需告知进度，只说「只读环境已配置」。

[Apple 个人密钥与 GET JWT scope 文档](https://developer.apple.com/documentation/appstoreconnectapi/generating-tokens-for-api-requests)；
[固定版本 asc 外部签发 token 文档](https://github.com/rorkai/App-Store-Connect-CLI/blob/7.12.0/website/src/content/docs/authentication.mdx#option-4-a-token-signed-elsewhere)。
GitHub 运行器只检查 JWT 声明的格式、时限和 GET scope，不验证签名；Apple 负责验证签名和 scope。
`ASC_READ_ONLY=1` 是 CLI 的额外保护，不是 Apple 授权。此仓库不签发 JWT；输入不同的构建或版本时，
可能需要为相应的构建、版本和关系资源 ID 重新签发（查询条件也要匹配）。未配置生产凭据，
也未使用真实 token 验证端到端兼容性。

## 运行预检

在 **Actions → iOS App Store review preflight (read-only) → Run workflow** 选择 `main`，
输入 `release_sha`（当前远端 `refs/heads/release` 的完整 40 位提交）、精确 `marketing_version`
（不是构建号）和成功的 `cloud_run_id`。手动运行的输入不应视为私密；仓库是公开的，
不要在输入中放任何密钥或私密信息。运行前后都会比对远端 release HEAD。SHA 变化时不生成成功摘要。工作流固定使用经过 SHA-256 校验的上游 `asc` 7.12.0 Linux AMD64 二进制，并复用
[本地预检](ios-release-preflight.md) 检查运行和上传来源、精确 iOS 构建和版本草稿、构建有效期以及现有
关联。公开日志和摘要只显示通用结果，不显示观察到的版本或 Apple 资源 ID；如需详情，在私密环境
运行本地预检。对于不在 release HEAD 上的历史取证同样用本地预检；不要改用「最新」构建。
预检只反映当时状态；进行任何手动操作之前，请在 App Store Connect 重新核对版本、构建关联和待审项目。

## 为什么没有自动送审

固定版本 `asc review submit --dry-run` 的上游代码可在没有待审 submission 时返回计划，
并且不会创建它；但仍需版本草稿、元数据及额外读取权限，本工作流没有运行该模拟命令。
`asc review submit --confirm` 在内部重新读取后可能更换不匹配的关联，也会附带草稿中的订阅项目。
直接针对 `reviewSubmissions/{id}` 也只固定 submission ID；先 GET 其 `/items`，再 PATCH
`submitted`，并不会原子地固定待审项目或关联的构建。Apple 官方 OpenAPI 4.6.1 对这些 GET/PATCH
没有声明 `ETag`、`If-Match` 或 `412` 条件失败响应；目前没有证据证明可安全条件写入，且没有对 Apple
执行写入试验。真实送审仍由所有者在 App Store Connect 手动完成。
