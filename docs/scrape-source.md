# 自定义刮削源

设置 › 媒体库与缓存 › 刮削 › 添加刮削源，填写自己的服务器地址，需要时再填令牌。MyPlayerGO 不提供也不推荐任何服务器。

支持两种接口，添加时自动识别：

- **MetaTube**：[metatube-community](https://github.com/metatube-community/metatube-sdk-go) 的服务端，直接填它的地址和令牌。
- **MyPlayerGO 接口**：下面这几个请求，任何语言都能写。

## 什么时候会用到

| 影片 | 顺序 |
| --- | --- |
| 文件名带编号，如 `ABC-123.mp4`、`[站点] abc-123-C.mp4`、`FC2-PPV-1234567.mp4` | 最先查自定义刮削源，编号必须完全一致 |
| 其他影片 | TMDB 等来源都正常回应且都没找到，才查自定义刮削源；片名必须几乎一致 |
| 在「修正匹配」里选中这个来源 | 只查它 |

`Dune-2021`、`Dune-1080` 这类像年份或分辨率的，以及带年份或集数的文件名，按其他影片处理。录像、样片等不会发送。顶部搜索框不会查自定义刮削源。

## MyPlayerGO 接口

全部是 `GET`，返回 UTF-8 的 JSON。填了令牌时，每个请求都带 `Authorization: Bearer <令牌>`；令牌不对返回 `401`，没有这个条目返回 `404`。`lang` 是资料语言，如 `zh-CN`，可以忽略。

### `/info`

```json
{ "api": "myplayergo-source", "version": 1, "name": "我的资料库" }
```

`api` 必须是这个值，`name` 是没填名称时显示的名字。

### `/search?q=<片名>&number=<编号>&kind=<movie|tv>&lang=<语言>`

`number` 只在文件名带编号时有，`kind` 只在能确定类型时有。最匹配的放在最前面，最多取 40 条。

```json
{
  "results": [
    { "id": "boats", "kind": "movie", "number": "DEMO-123", "title": "Paper Boats", "year": 2021, "poster": "pics/boats.jpg" }
  ]
}
```

`id` 是自己的文字编号，最长 300 个字符，不能变。除了 `id` 和 `title`（或 `number`）都可以不写；还可以有 `originalTitle`、`aliases`（别名数组）和 `overview`。

### `/details?id=<id>&kind=<movie|tv>&lang=<语言>`

一个条目，除上面的字段外还可以有：

```json
{
  "id": "boats", "kind": "movie", "title": "Paper Boats", "year": 2021,
  "overview": "……", "tagline": "……", "genres": ["剧情"], "rating": 8.1, "runtime": 95,
  "poster": "pics/boats.jpg", "backdrop": "pics/boats-wide.jpg", "logo": "pics/boats-logo.png",
  "directors": ["……"], "studios": ["……"], "officialRating": "PG",
  "cast": [{ "name": "……", "role": "……", "photo": "pics/someone.jpg" }]
}
```

`rating` 满分 10，`runtime` 是分钟。`officialRating` 写 `XXX` 或 `JP-18+` 的是成人影片，打开「模糊成人海报」后会模糊它的图片。

### `/episode?id=<id>&season=1&episode=2&lang=<语言>`

剧集才需要，没有就返回 `404`。特别篇的 `season` 是 `0`。

```json
{ "title": "……", "overview": "……", "still": "pics/s1e2.jpg", "runtime": 41 }
```

## 图片和限制

- 图片地址可以是相对地址（相对于填写的地址），也可以是完整地址，但必须在同一台服务器上，别处的会被忽略。
- 不跟随到其他服务器的跳转。
- JSON 最大 4 MB，图片最大 16 MB；请求至少间隔 0.5 秒，60 秒没有回应算超时。
- 地址随账户同步，令牌不同步，只保存在填写它的电脑上；导出的配置文件里包含令牌。
