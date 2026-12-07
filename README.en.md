# Discourse Guest Content Preview

[简体中文](README.md) | **English**

Guests can read the first **50%** of the opening post by default. A “Log in to view more replies” link appears when replies are hidden. Administrators can choose how many complete replies guests can read. After signing in, readers can access the full discussion according to their forum permissions.

By HansJack · [Repository](https://github.com/vscn-studio/discourse-guest-content-preview)

## How previews work

Topic pages, post JSON, RSS feeds and raw endpoints follow the same guest reading rules. Raw endpoints return a restricted opening post as plain preview text. Search results and similar-topic suggestions draw their excerpts from text the guest can read. Viewing the edit history of a restricted post requires a signed-in account with the appropriate permissions.

The opening post is trimmed to the configured percentage, rounded down. A visible character, including a multi-codepoint emoji, counts as one unit. Each image, audio clip or video also counts as one unit. The visible portion keeps formatting such as paragraphs, lists, code blocks, tables and emoji. Site banners, guidelines, terms of service and privacy pages use the original Discourse content.

Replies are selected in post-number order. Deleted or hidden replies and status changes do not use a slot. Remaining regular replies require login. Topic, category and author-group exclusions also apply to replies.

## Installation

The plugin was developed against Discourse `2026.5.0-latest`.

### Docker deployment

Add the clone command to the existing `hooks.after_code` list in `containers/app.yml` in your Discourse deployment directory.

```yaml
hooks:
  after_code:
    - exec:
        cd: $home/plugins
        cmd:
          - git clone https://github.com/vscn-studio/discourse-guest-content-preview.git
```

Rebuild from the deployment directory. The commands below use the standard path `/var/discourse` and container name `app`. Substitute the values for your installation.

```sh
cd /var/discourse
./launcher rebuild app
```

### Local development

Place the plugin source in `plugins/discourse-guest-content-preview/` inside your Discourse checkout. You can also clone it from the root of that checkout.

```sh
git clone https://github.com/vscn-studio/discourse-guest-content-preview.git plugins/discourse-guest-content-preview
```

Restart Rails and the frontend development server to load the plugin.

## Configuration

Open **Plugins → Guest Content Preview** in the admin area or search for `guest_content_preview` in site settings. Exclusions apply only to posts that guests already have permission to view.

| Setting | Default | Purpose |
| --- | --- | --- |
| `guest_content_preview_enabled` | `true` | Enable guest previews. Turn off to use the standard Discourse post display. |
| `guest_content_preview_percent` | `50` | Percentage of the opening post guests can read, from 0 to 100. At `0`, the body shows only the login link. At `100`, guests see the full opening post. |
| `guest_content_preview_visible_replies` | `0` | Number of complete replies to show. Use `0` to hide all regular replies, a positive number to show the first few, or `-1` to show all replies. |
| `guest_content_preview_excluded_categories` | Empty | Show the opening post and replies in full in these categories. Select subcategories separately. |
| `guest_content_preview_excluded_author_groups` | Empty | Show posts written by members of these groups in full. Each reply is checked against its own author’s groups. |
| `guest_content_preview_excluded_topics` | Empty | Show the opening post and all replies in these topics in full. Enter one topic ID per item, such as `123` in `/t/example/123/4`. |
| `guest_content_preview_crawler_ip_ranges` | Empty | Official crawler IP addresses or CIDR ranges eligible for full topic HTML. Enter one per item. |

For example, set the opening post percentage to `30`, the visible reply count to `2`, and exclude the announcements category. Guests can read announcements and their replies in full. In other discussions, they see the first 30% of the opening post and the first two replies.

## Search engines

By default, crawlers receive the same preview as guests. Discourse supplies the page title, canonical URL and pagination links. On server-rendered topic pages, the plugin marks content that requires login with `isAccessibleForFree` and `hasPart`.

To allow full-text indexing, enter the crawler addresses published by the search engine in `guest_content_preview_crawler_ip_ranges` and keep the list up to date. A request must match both a configured IP range and a supported user agent (Googlebot, bingbot, Baiduspider or YandexBot). The site's crawler access rules also apply.

Full-text access applies only to topic HTML. These responses carry `Cache-Control: no-store`. JSON, RSS and raw endpoints follow the usual guest preview settings. If your forum uses a CDN or reverse proxy, configure it to forward the client IP and configure Rails to trust the proxy.

## Development and testing

Run the standalone tests from the plugin directory with RSpec, Rails, Loofah and an HTML5-capable build of Nokogiri. They cover post trimming, reply visibility, exclusions and crawler detection.

```sh
rspec spec/lib
```

To run the full plugin suite, including request tests for topic pages, post endpoints, RSS and permissions, run this command from the root of a Discourse checkout with its test database configured.

```sh
LOAD_PLUGINS=1 bundle exec rspec plugins/discourse-guest-content-preview/spec
```

## Feedback

Include your Discourse version, preview percentage and steps to reproduce. Note whether you were signed in and which page or endpoint showed the issue. [Report an issue](https://github.com/vscn-studio/discourse-guest-content-preview/issues)
