# Sources of your own

Settings › Library & Cache › Metadata Scraping › Add Source: enter the address of a server of yours, and a token if it needs one. MyPlayerGO neither provides nor recommends any server.

Two interfaces are supported and recognised by themselves:

- **MetaTube**: the server of [metatube-community](https://github.com/metatube-community/metatube-sdk-go). Enter its address and token.
- **The MyPlayerGO interface**: the few requests below, in any language you like.

## When it is asked

| Film | Order |
| --- | --- |
| The file is named after a number: `ABC-123.mp4`, `[site] abc-123-C.mp4`, `FC2-PPV-1234567.mp4` | Your sources first; the number must be exactly the same |
| Any other film | Only when TMDB and the others all answered and none knew it; the title must be nearly the same |
| The source is picked in Fix Match | That source alone |

Names like `Dune-2021` and `Dune-1080` (a year, a resolution), and those with a year or an episode, count as other films. Recordings and samples are never sent. The search box at the top never asks your sources.

## The MyPlayerGO interface

Every request is a `GET`, every answer JSON in UTF-8. With a token set, each request carries `Authorization: Bearer <token>`; answer `401` when it is wrong and `404` when there is no such entry. `lang` is the language of titles, such as `en-US`; you may ignore it.

### `/info`

```json
{ "api": "myplayergo-source", "version": 1, "name": "My library" }
```

`api` must have this value; `name` is shown when the user enters none.

### `/search?q=<title>&number=<number>&kind=<movie|tv>&lang=<language>`

`number` is there only for a file named after one, `kind` only when it is certain. Best match first; 40 results are read.

```json
{
  "results": [
    { "id": "boats", "kind": "movie", "number": "DEMO-123", "title": "Paper Boats", "year": 2021, "poster": "pics/boats.jpg" }
  ]
}
```

`id` is a text of your own, up to 300 characters, and must not change. Everything but `id` and `title` (or `number`) is optional; `originalTitle`, `aliases` (an array) and `overview` are read too.

### `/details?id=<id>&kind=<movie|tv>&lang=<language>`

One entry, with these besides the fields above:

```json
{
  "id": "boats", "kind": "movie", "title": "Paper Boats", "year": 2021,
  "overview": "…", "tagline": "…", "genres": ["Drama"], "rating": 8.1, "runtime": 95,
  "poster": "pics/boats.jpg", "backdrop": "pics/boats-wide.jpg", "logo": "pics/boats-logo.png",
  "directors": ["…"], "studios": ["…"], "officialRating": "PG",
  "cast": [{ "name": "…", "role": "…", "photo": "pics/someone.jpg" }]
}
```

`rating` is out of 10, `runtime` in minutes. An `officialRating` of `XXX` or `JP-18+` marks an adult film: its pictures are blurred while Blur Adult Posters is on.

### `/episode?id=<id>&season=1&episode=2&lang=<language>`

For series only; answer `404` without one. Specials have `season=0`.

```json
{ "title": "…", "overview": "…", "still": "pics/s1e2.jpg", "runtime": 41 }
```

## Pictures and limits

- A picture's address may be relative (to the address entered) or complete, but must be on the same server; others are ignored.
- Redirects to another server aren't followed.
- JSON up to 4 MB, pictures up to 16 MB; requests are at least half a second apart and time out after 60 seconds.
- The address is synced with the account; the token isn't and stays on the computer it was entered on. An exported config file contains it.
