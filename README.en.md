# Discourse Guest Content Preview

[简体中文](README.md) | **English**

Guests can read the first **50%** of the opening post and each reply by default. The gradient and “Log in to read the full post” link sit at the bottom of each preview. Topic titles and lists keep their usual layout. After signing in, readers return to the same post and can read it in full if their forum permissions allow.

By HansJack · [Repository](https://github.com/vscn-studio/discourse-guest-content-preview)

## How previews work

The server trims post bodies when it builds topic pages, post JSON and RSS feeds. Raw endpoints return the same preview as plain text. Search results and similar-topic suggestions draw their excerpts from text the guest can read. Viewing the edit history of a previewed post requires a signed-in account with the appropriate permissions.

The preview length is calculated separately for each post and rounded down. A visible character, including a multi-codepoint emoji, counts as one unit. Each image, audio clip or video also counts as one unit. A ten-character reply shows its first three, five or seven characters at 30%, 50% or 70%, respectively.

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

Search for `guest_content_preview` in the admin site settings. Exclusions apply only to posts that guests already have permission to view.

| Setting | Default | Purpose |
| --- | --- | --- |
| `guest_content_preview_enabled` | `true` | Enable guest previews. Turn off to use the standard Discourse post display. |
| `guest_content_preview_percent` | `50` | Percentage of each post guests can read, as a whole number from 0 to 100. At `0`, the body shows only the login link. At `100`, guests see the full post. |
| `guest_content_preview_excluded_categories` | Empty | Show the opening post and replies in full in these categories. Select subcategories separately. |
| `guest_content_preview_excluded_author_groups` | Empty | Show posts written by members of these groups in full. Each reply is checked against its own author’s groups. |
| `guest_content_preview_excluded_topics` | Empty | Show the opening post and all replies in these topics in full. Enter one topic ID per item, such as `123` in `/t/example/123/4`. |
| `guest_content_preview_crawler_ip_ranges` | Empty | Official crawler IP addresses or CIDR ranges eligible for full topic HTML. Enter one per item. |

For example, to show announcements in full and give guests a 30% preview of other discussions, set the percentage to `30` and exclude the announcements category. If you also exclude the moderators group, replies written by moderators appear in full in other discussions. Replies from other authors in the same topic follow the 30% setting.

## Search engines

By default, crawlers receive the same preview as guests. Discourse supplies the page title, canonical URL and pagination links. On server-rendered topic pages, the plugin marks content that requires login with `isAccessibleForFree` and `hasPart`.

To allow full-text indexing, enter the crawler addresses published by the search engine in `guest_content_preview_crawler_ip_ranges` and keep the list up to date. A request must match both a configured IP range and a supported user agent (Googlebot, bingbot, Baiduspider or YandexBot). The site's crawler access rules also apply.

Full-text access applies only to topic HTML. These responses carry `Cache-Control: no-store`. JSON, RSS and raw endpoints follow the usual guest preview settings. If your forum uses a CDN or reverse proxy, configure it to forward the client IP and configure Rails to trust the proxy.

## Development and testing

Run the standalone tests from the plugin directory with RSpec, Rails and an HTML5-capable build of Nokogiri. They cover post trimming, exclusions and crawler detection.

```sh
rspec spec/lib
```

To run the full plugin suite, including request tests for topic pages, post endpoints, RSS and permissions, run this command from the root of a Discourse checkout with its test database configured.

```sh
LOAD_PLUGINS=1 bundle exec rspec plugins/discourse-guest-content-preview/spec
```

## Feedback

Include your Discourse version, preview percentage and steps to reproduce. Note whether you were signed in and which page or endpoint showed the issue. [Report an issue](https://github.com/vscn-studio/discourse-guest-content-preview/issues)
