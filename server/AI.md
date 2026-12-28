# Vouser AI 会员服务

## 上线前

1. 现有账户服务以数据库里的有效会员状态为准，包括试用和终身会员。当前客户端开通会员的接口未验证支付凭证。正式计费前应接入支付验证，或在入口层限制自助开通，仅由管理员授予会员。核对已有会员名单，并确认生产登录凭证验证已启用。
2. 使用现有部署方式同步 `vouser_server.py`、`vouser_ai.py` 及 `admin/`。重启时自动增加 SQLite 的 `ai_usage` 表。已有部署脚本已包含新模块。若只更新程序，请保留线上密钥、环境文件和数据库，不要用开发机的环境文件覆盖。
3. 使用同机 HTTPS 反向代理。将服务环境变量 `VOUSER_HOST` 设为 `127.0.0.1`，在服务器防火墙关闭公网直连 8080，公开 HTTPS 端口。注意现有 deploy.sh 会尝试开放 8080，切换前请评估旧版 App 的连接。AI 路由只接受来自本机或直接 TLS 的连接，不信任客户端提交的转发头。以下为同机 Caddy 配置示例，请将示例域名换成实际域名。

```caddy
vouser.example.com {
    reverse_proxy 127.0.0.1:8080
}
```

4. 将 Xcode 用户定义构建设置 `VOUSER_SERVER_URL` 或 GitHub Actions 同名仓库变量设为该账户服务的 HTTPS 根地址，例如 `https://vouser.example.com`。这是所有 Vouser 服务共用的地址，不是模型厂商的地址。未设置时使用 https://albertmc.top/vouser-admin 。线上完整后台位于 https://albertmc.top/vouser-admin/ ，Nginx 将其映射至 /admin/，将 /vouser-admin/api/ 映射至 /api/。
5. 在 HTTPS 网站的 `/admin/` 登录，进入「Vouser AI 配置」。填写提供商名称、兼容 OpenAI 的协议、含版本路径的 HTTPS API 地址、模型 ID、密钥及每日次数。打开会员 AI 开关并保存。设置对后续请求生效。后端仅连接公网上的 HTTPS 模型接口，不跟随重定向。Responses 联网搜索需要模型支持 web_search。
6. 会员在「我的 → 设置 → 偏好设置 → Vouser AI」开启「使用 Vouser 配置」。可看到提供商、模型与今天剩余次数。自带密钥模式仍由设备直接请求。

## 数据及计量

- 默认关闭，默认额度为每账号每天 20 次。按北京时间自然日计算，同账号各设备共享。修改额度不会清零。请求发出前在 SQLite 事务内预占，提供商连接错误或返回无效时退回。用户关闭页面或模型回复未能转成旅行卡片时，已经取得的有效模型回复仍计费。进程在预占和退款之间异常退出可能保留一次计数。
- 配置及密钥保存在数据库同目录的 `.vouser-ai.json`。Linux 上以 0600 权限原子写入，文件本身未加密。不要发布、提交或将其放入静态资源目录。更换 API 地址时需重新输入密钥。停用服务不会清空密钥，可另选清除。服务端不将对话正文写入数据库。
- 管理员使用 `X-Admin-Token` 请求 `GET/POST /api/v1/admin/settings/ai`。GET 仅返回密钥是否存在。会员使用登录 Bearer 令牌请求 `GET /api/v1/ai/status` 和 `POST /api/v1/ai/chat`，请求仅接受对话 messages 和 search 标记作为转发参数。额度耗尽时返回 429。
- 在 server 目录执行 `python -B -m unittest test_vouser_ai.py`，测试使用临时数据库和模拟模型响应。后台源码变更后，在 admin-web 下执行 `npm run build` 重新生成静态资源。
