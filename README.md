# Discourse 访客正文预览

**简体中文** | [English](README.en.md)

访客默认可阅读话题首帖和每条回复的前 **50%**。渐变遮罩和“登录后阅读全文”链接位于正文底部，标题和话题列表照常显示。读者登录后回到原楼层，按论坛权限阅读全文。

作者 HansJack · [项目仓库](https://github.com/vscn-studio/discourse-guest-content-preview)

## 预览规则

服务器在生成话题页面、帖子 JSON 和 RSS 时截取正文。原文接口返回同一段预览的纯文本，站内搜索和相似话题的摘要也取自访客可读的内容。查看这些帖子的编辑历史需要登录并具有相应权限。

预览长度按每条帖子单独计算，向下取整。一个汉字、一个组合表情、一张图片或一段音视频各计一个单位。十个汉字的回复设为 30%、50% 或 70% 时，访客分别可以看到前三个字、前五个字或前七个字。

## 安装

开发参考版本为 Discourse `2026.5.0-latest`。

### Docker 部署

在 Discourse 部署目录的 `containers/app.yml` 中，将克隆命令加入已有的 `hooks.after_code` 列表。

```yaml
hooks:
  after_code:
    - exec:
        cd: $home/plugins
        cmd:
          - git clone https://github.com/vscn-studio/discourse-guest-content-preview.git
```

在部署目录重建容器。以下命令使用标准路径 `/var/discourse` 和容器名 `app`，自定义部署请替换相应值。

```sh
cd /var/discourse
./launcher rebuild app
```

### 本地开发

将插件源码放在 Discourse 的 `plugins/discourse-guest-content-preview/` 目录下。也可以从 Discourse 仓库根目录克隆插件。

```sh
git clone https://github.com/vscn-studio/discourse-guest-content-preview.git plugins/discourse-guest-content-preview
```

重启 Rails 和前端开发服务器，即可在站点设置中配置插件。

## 配置

在管理后台的站点设置中搜索 `guest_content_preview`。排除规则只对访客原本有权查看的帖子生效。

| 设置 | 默认值 | 用途 |
| --- | --- | --- |
| `guest_content_preview_enabled` | `true` | 启用访客正文预览。关闭后使用 Discourse 原有的正文显示方式。 |
| `guest_content_preview_percent` | `50` | 访客可读的正文百分比，取 0–100 的整数。`0` 只显示登录链接，`100` 显示全文。 |
| `guest_content_preview_excluded_categories` | 空 | 这些分类的首帖和回复显示全文。需要包含的子分类请单独选择。 |
| `guest_content_preview_excluded_author_groups` | 空 | 这些用户组的成员发表的帖子向访客显示全文。首帖和每条回复分别按作者判断。 |
| `guest_content_preview_excluded_topics` | 空 | 指定话题的首帖和所有回复显示全文。每项填写一个话题 ID，例如 `/t/example/123/4` 中的 `123`。 |
| `guest_content_preview_crawler_ip_ranges` | 空 | 可抓取话题 HTML 全文的搜索引擎官方 IP 地址或 CIDR 网段，每项一个。 |

例如，要让访客阅读完整公告，同时只看普通讨论的前 30%，可将预览比例设为 `30`，再将公告分类加入排除列表。若还排除了版主组，版主在普通讨论中的回复也会显示全文，同一话题中其他作者的回复仍按 30% 预览。

## 搜索引擎

默认情况下，爬虫读取与普通访客相同的预览。Discourse 负责页面标题、规范链接和分页链接。插件在服务端渲染的话题页上用 `isAccessibleForFree` 和 `hasPart` 标记需要登录才能读完的正文。

需要全文索引时，在 `guest_content_preview_crawler_ip_ranges` 中填写搜索引擎公布的抓取地址，并随官方列表更新。爬虫的来源 IP 须匹配所填地址或网段，User-Agent 须匹配 Googlebot、bingbot、Baiduspider 或 YandexBot。站点已有的爬虫访问规则同样生效。

全文抓取仅适用于话题 HTML 页面，响应带有 `Cache-Control: no-store`。JSON、RSS 和原文接口均使用普通访客的预览规则。使用 CDN 或反向代理时，请确认代理传递真实客户端 IP，并在 Rails 中将实际代理配置为可信代理。

## 开发与测试

在插件目录中运行独立测试，需要 RSpec、Rails 和支持 HTML5 的 Nokogiri。测试涵盖正文截取、排除规则和爬虫识别。

```sh
rspec spec/lib
```

在已配置测试数据库的 Discourse 仓库根目录运行完整插件测试，检查话题页面、帖子接口、RSS 和用户权限。

```sh
LOAD_PLUGINS=1 bundle exec rspec plugins/discourse-guest-content-preview/spec
```

## 反馈

反馈问题时请附上 Discourse 版本、预览比例和复现步骤，并注明当时的登录状态以及出现问题的页面或接口。[提交问题](https://github.com/vscn-studio/discourse-guest-content-preview/issues)
