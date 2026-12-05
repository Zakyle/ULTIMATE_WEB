# JavDB 视频插件（video.javdb）

网页解析型插件，给视频库提供：搜索、详情（标题 / 封面 / 演员 / 标签 / 预览图 / 磁链）、按番号补全、演员搜索与演员作品。

## 配置（设置 → 第三方配置 → JavDB）
- **站点域名**：默认 javdb.com，打不开时填镜像域名。
- **登录 Cookie**：浏览器登录 javdb 后，从开发者工具复制整段 Cookie（或只填 `_jdb_session` 的值）。
  支持 `a=b; c=d`、JSON、`[{name,value}]` 导出格式。FC2 等内容必须登录才能搜到。留空保存不会清掉已有 Cookie。
- **HTTP 代理 / 超时 / 重试 / 请求间隔**：按需调整，间隔太小容易被 Cloudflare 拦截。

## 行为说明
- 页面被重定向到登录页时报「需要登录」，不会把登录页当成影片（避免标题变成「登入」）。
- 按番号补全只接受番号完全一致的结果；详情需要登录时退回到搜索列表里的标题 / 封面。
- 安装了 `curl_cffi` 时用它模拟浏览器指纹，否则用 `requests`；依赖 `beautifulsoup4`（有 `lxml` 更快）。

## 测试
```
python -m pytest plugins/video.javdb/tests -q
```
