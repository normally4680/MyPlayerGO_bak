# iOS: where the work stands

Kept current so that it can go on in a new session. Rules: [DESIGN.md](DESIGN.md).

## Decisions and reasons

| Decision | Why |
| --- | --- |
| Our own Xcode project with Xcode's synchronized folders | mygo's iOS host is built with `swiftc` around a web page and has no project; we need SwiftPM packages, signing, a scheme for tests. New files belong to the app without touching the project file, so several people can work at once. |
| The Go backend is a C archive (`ios/backend`), a Go module of its own with `replace github.com/egoist/mygo => ./mygo` | The whole of `internal/service` compiles unchanged: the stand-in turns mygo's events into callbacks and makes windows and dialogs do nothing. No change for Windows and macOS. A module below the repository's path may import `internal/…`. |
| Shared Go code: a few tiny changes (a build tag in `winx_darwin.go`, the block cache's size became a variable), the rest are files with `_ios.go` or a build tag | `GOOS=ios` also takes `_darwin.go` files; AppKit isn't there. |
| `mpv.Controller` stays, connected to the Swift player by an in-process pipe that speaks mpv's IPC (`internal/mpv/host_ios.go`) | History, progress on servers, skipping intros, live comments, subtitle translation, live reconnects and downloads all talk to the controller. This way they work as they are. |
| Swift calls are generated from the Go types (`tools/genswift`) | 170 calls, 120 types, checked by both compilers. |
| Files of shares (SMB, NFS, SFTP, FTP, WebDAV): bytes straight from Go into the engine's `IOReader`, no HTTP | One copy less, real cancelling, read-ahead in Go (measured 880 MB/s with 5 ms per block of latency), shared block cache and disk cache. |
| WebDAV through Go as well, not as an address | Its sign-in, redirects to cloud drives, self-signed certificates and user agent rules are in the Go client; and the disk cache works. |
| Emby, Jellyfin, Plex: the address goes to the engine with its headers | They answer ranges; the engine's own reader is made for that. Only with 忽略证书错误 on do the bytes go through Go, which knows that server's rule. |
| The gateway serves pictures and subtitle files only | Never the film. |
| After a return from the background the gateway is checked and opened again on its address, the engine reloads at the position if the clock doesn't go on | iOS ends the sockets of suspended apps (AetherEngine #1372, #1373). |
| AetherEngine 7.85.0, exact, unpatched; traits `DolbyVisionFelCurves`, `DolbyVisionStillReshaping` | See `Packages/PlayerEngine/API.md`. |
| libass in a dynamic framework with FreeType, HarfBuzz and FriBidi | FriBidi is LGPL. |
| Passwords stay in the backend's data file, inside the app's sandbox with iOS's data protection | As on the desktop, but encrypted by the system while the phone is locked after a restart, and no other app can read it. A Keychain key around the file is open. |
| 网盘 left out | It runs OpenList as a program; iOS starts none. |

## Done, and how it was tested

(kept below, newest last)

- Backend in the app, typed calls, events: unit tests.
- SMB, WebDAV, NFS, SFTP, FTP: listed, read and played in the simulator, about 1.1 s from the tap to a moving picture (1080p H.264, servers on this Mac).
- Seeks: 20 in the app at most 0.05 s; 200 per container in the engine's tests, 0 wrong.
- A server that vanishes while playing: an error in plain words after 39 s (SMB tries again for a while by itself), playing goes on after 重试 once it is back.
- Dolby Vision Profile 5, 7 MEL, 7 FEL, 8.1, 8.4, HDR10+, HLG: named correctly in the simulator. How they look: 待真机.
- libass: drawings, movement, karaoke; 20 ms a frame for 30 turning, blurred lines in a debug build.
- Sources: adding by hand, testing, browsing: UI tests.
- Unsigned IPA: arm64, checked by `scripts/build-ipa.sh`.
- 50 films opened and closed through the whole chain: 192 MB after ten, 194 MB after fifty, no reader left behind.
- Emby 4.10 and Jellyfin 12: details of every film of the lab read.
- Disk cache (2 GB by default), read-ahead, the next film's start read in the last minute: Go tests; by hand.
- Downloads, going on in the background with iOS's own progress (`BGContinuedProcessingTask`): the queue is tested by the desktop's tests, the background part is 待真机.
- Design kit, shell, settings; player; library: see the reports in the commits.

## Review of the core (22 December), worked in

A fresh reviewer found 12 things; all are fixed. What was tested:

- A film no longer gets the position of the one before it, a closed one doesn't start, songs aren't skipped, 重试 and 从头播放 start at the right place: `ios/Tests/SwitchingTests.swift`, 11 tests, with the fake and the real engine.
- Dead connections after a change of network or a suspension are dropped: a waiting read goes on within 0.25 s on SMB, WebDAV, SFTP and NFS (`internal/vfs/hostdrop_lab_test.go`; before: 30 s, or for ever). FTP isn't in that test.
- A cache file whose map was lost is used again: Go test.
- By reading and compiling only, 待真机: files from the Files app opened again later, downloads going on after iOS stopped them, the hint at the local network permission, Plex sign-in after leaving the app, no playing on by itself after locking, no iCloud backup of downloads, a device id of its own at Jellyfin and Emby (the desktop versions share one name per system, so two PCs of one account may sign each other out: not touched).
- After the changes: whole chain, 50 films opened and closed (277 MB after ten, 292 MB after fifty, in one process with the HDR tests before it), all Go tests, `go vet` for the three desktop targets.

Left as it is: without a change of network a silent SFTP server can hold a read for longer than the 30 s watchdog, because closing waits for the server (`sftpConn.Close`, shared code).

## Second round on player, shell, sources, downloads, settings (22 December), done

A fresh reviewer went through every screen and through what was built but never tried.

- Tried and working in the simulator: keyboard (except Esc), pinch, hold and slide for speed, changing channels, rewinding live TV, a channel that drops, screenshot with its permission, shuffle and repeat, 弹幕, an online subtitle, translation, a link by hand, turning with a card open, a second film while one is minimised, downloads over a restart. 30 minutes with 278 random moves: memory steady around 640 MB (before the last fixes).
- Only partly shown: two-finger tap, sleep timer, brightness and volume swipes, a file from another app.
- Not proven: Esc (the test tool doesn't deliver it), pointer, VoiceOver's reading order; the audit finds three elements without a name in the player.
- The picture can be fitted or filled, nothing else (no stretching, no forced ratio).
- ASS: long lines without spaces wrap (libunibreak), spoken lines only.
- Subtitle translation: a line whose words change under the same id is drawn anew, the card says when it is done, no empty frames at a refresh.

## Library, second round (22 December, evening)

A second author went through home, library, pages and search, tried what was only built, and repaired it. New: `MediaProbe` in the package and `FileDetails` in the app: a file's page says what the file is (Dolby Vision with profile and layer, HDR10+, Atmos, DTS:X, every track), read from its first bytes in some 10 to 60 ms over SMB, 0.6 s for a disc image; kept in the caches folder; never beside a film that opens or buffers.

Good to know:

- A server that is away: `ScanAllSources` returns nothing for it and says so only in the server's status. `LibraryStore` keeps its films, over a start too. THE DESKTOP EMPTIES ITS LIBRARY (and its cache) IN THIS CASE.
- Emby doesn't send the folder of a disc (404) and calls an image `video/iso`; the app asks for `stream.iso`, then it plays as a disc.
- In menus a `Picker` makes two rows of a two-line label: `MenuOption` instead. Pickers of photos and files hung on a `Section` of a form never open: hang them on a row.
- SwiftUI's navigation controller ignores the style of its bar for the status bar: `lightStatusBar()` teaches it UIKit's rule.
- 移除匹配 writes the file's own name down as the user's own data: nothing else keeps the automatic matching away.
- `LibraryTests/testDownloadButton` takes four to eight minutes: the backend tries that long before it gives up.

## Before the first phone (22 December, late)

- The owner tests on the iPhone: only what gets in the way of that is repaired now, the rest is under Open.
- Films get there over the cable: `scripts/copy-films.sh`. Folders in the app's documents are offered in 添加媒体来源; tested in the simulator with playing, a restart and a new installation (`SourcesTests/testFilmsFromTheCable`). `devicectl` itself has never run against a phone.
- `scripts/install-iphone.sh` says which commit it builds, and which changes aren't committed.
- Search has a row of scopes of its own: the system's lies on the results when the word wasn't typed (iOS 27.2).
- The test lab ends with the session that started it: `testlab/lab.sh start` again.

### The full run of 23 December (tests and texts only changed after it)

- Unit tests 74 of 74. Engine package 52 of 52 (before a change to local files). Go: all tests, `go vet` for the three desktop targets, and the shared Go code hasn't changed since. The iOS-only Go tests pass but for `TestManualCheckOnlyReports`, which looks for a Windows or Mac installer.
- Interface: live TV 7, player 23, sources, launch and local accounts 5, iPad keyboard 3: all passed. Library 26 of 30; of the four, `testTracksChosenBeforePlaying` passed twice when repeated, the audit lacked its folder and passed with it, `testMatchFilmRestored` had another test between it and the one it follows (renamed), `testMatchShowByHand` see below.
- Accounts: `testlab/sync-test.sh` on WebDAV, all checks right.

## First test on the iPhone 17 Pro Max, iOS 27.2 (23 December)

- Installed over the cable with `install-iphone.sh`, films with `copy-films.sh`. The owner played H.264, HEVC 4K60, Dolby Vision 5, 8.1 and 7 FEL, HDR10+ and HLG and reported no fault with them.
- Picture in picture closed at once: the engine's switch for background playback is for the small window too, and 后台播放声音 is off by default. Now it is on while the window is (`allowBackground`). Back in the app the picture returns to its place if leaving had made it small. `PlayerExtrasTests/testPictureInPicture`, iPad simulator only.

### The owner's list after the first round (23 December), done

- Tabs without names, a tab 文件 for file servers, folders and downloads, our own app icon, picture in picture on leaving off by default, no switch for less motion, the search field of a folder stays, the gauge's needle upright.
- Sync never ran on the phone: an installation ended the app while a cloud account was being added, which left it without the server its folder is on. `HostRestoreSyncServer` takes the server from the other account, at the start and when the account is chosen. `AccountTests/testPhoneAddsAsNew` covers the way there.
- Turning, the flight between player and bar, closing the bar: `BarTests`. While the phone turned, positions that trembled by parts of a point were written into the state and the player was laid out again for seconds: geometry goes in whole points now.
- In landscape the test tool reads the screen slowly (seconds); without it there is no pause.
- Wireless: `devicectl` reaches the phone over the same Wi-Fi without the cable once it was paired.

### The owner's second list (23 December)

Seen in the simulator; what only the phone can show is marked.

- Pages: 主页 shows one media library with a switch, and a hero that goes round; 我的 has history, favourites, downloads (with what loads now) and pinned folders, in an order of one's own; 媒体库 has every server and folder.
- UIKit now: the tabs, the iPad's sidebar and the bar of the small player (`ShellTabs`), the lists (`KitList`), the hero (`HeroStage`). The pages inside a tab are still SwiftUI's `NavigationStack`.
- A row is held and moved (`KitList.carry`). Until 23 December it couldn't be: a plain `UICollectionView` has no gesture for it, only `UICollectionViewController` brings one. `BarTests/testDragRowAndAddSheet`.
- Icons: outlined, filled only for what is chosen or on. The outline of the house is cut from the filled one, without the door.
- Folders: size, length and date; formats behind 设置 › 外观 › 文件列表显示画质标签, off by default. The search field is a part of the page.
- Player: made small it pauses (or goes on, or closes: a setting); ring on its button, speed at the upper right, Apple's turning icon, no glass under the title; another episode takes the page's place.
- Settings: the tab bar may stay while scrolling.
- 待真机: the volume line with the phone's buttons, the network speed over a real network, the hero's motion, turning, the title over a bright picture.

Good to know about `UITabBarController` (iOS 27.2): every tab at the root needs a view controller, a group too, or `setTabs` throws; a group shows its own controller and not the one of the tab chosen in it, so `GroupHost` holds the pages of the servers and folders; choosing a tab that was just removed throws; a tab that is touched again asks `shouldSelectTab` and does nothing by itself when its controller isn't a `UINavigationController`; content of the accessory keeps the safe area of the screen's edge when the bar is small, so `MiniBar` ignores it.

### The owner's third list (23 December)

`UITests/WishTests` goes through it.

- The line of time: letting go gives the player back at once. It used to wait for the engine's jump, on a slow net for many seconds, with the buttons and the ring hidden (`PlayerUI.landing` is where the line stands meanwhile). The still shows once there is one, never as a black box; one that is still being read is given up when the finger lets go.
- Waiting: the ring stands alone in the middle of the screen, the play button goes (since v0.2.4 it goes around that button while the controls show). Jumps count as waiting too.
- The net's speed is an island of its own and stays at 0. It is the mean of 3 s, of 12 s while the film waits: whole blocks are counted, and on a slow net one takes seconds. Only for films that don't lie on the phone, and with 播放时显示网速 on.
- The chapter's name has no bed any more: in the glass style the bed lay over the words. A tap on the time at the end changes between what is left and the whole length.
- Gestures: a page of their own with a picture of the player (`GestureSettings`, `Gestures` in `Preferences`): double tap and slide for each part of the screen, seeking, holding, two fingers, how wide and how fast. As they come: left brightness, right volume, double tap pauses everywhere, holding is 2x (3x until the list below).
- Home: the hero has the media server's suggestions, without what is being watched; without a media server films of the folders, others each day.
- Pages measure themselves from the whole screen (`GeometryProxy.pageSize`): their pictures changed height as the small player came and went.
- 我的 (`KitBoard`, UIKit): pinned folders first, then history, favourites and downloads as shelves. The pins are the desktop's sidebar pins (`SavePins`) and go along with the account; the phone's own from before are taken over once.
- People: a file's actor opens a page too. Every media server is asked for the name, and the matched files are on it. A server's film opened from the history opens its page on the server, not the one for files.
- Another episode comes into the open page (`Router.now`, `Exchange`): the picture stays, the words slide, the page goes to its top.

### Three features of the desktop, and six faults the owner found (23 December)

- 观影票根 and 票夹 (`Features/Tickets`): a pass near the end of a film or on leaving it, painted as the desktop paints it, with stars, a line of one's own, colours, sharing. `TicketTests`.
- 服务器测速 (`SpeedTestSheet`), and the home in three styles (`Preferences.homeStyle`).
- Speed: 2x at most for films, 3x for music. Beyond 2 AVPlayer shows keyframes alone on the phone; the engine's authors stop at 2 for that reason, and we went past them. The simulator never showed it. A stored 3x becomes 2x.
- The small player goes with a swipe to either side.
- The page first: files in folders, 继续观看 and the history open their page; the mark on the picture plays. `PageFirstTests`.
- Subtitle files a media server has beside a film: `internal/vfs/hostsubs.go`, for iOS alone, through the gateway (`/host/sub/`), so that the token stays inside. On the film's page and in the player. Not VobSub, which is two files. The desktop has nothing for it.
- 媒体信息 without playing: in the menus of files, films, history and pages (`MediaInfoSheet`).
- The home halted for up to 0.6 s (simulator) when the hero or a new row came back into view: SwiftUI's lazy stack made them anew each time. The home and a server's page are `KitBoard` now; its rows live as long as the page, are made ahead while nothing moves, and every height is known before. `-meter -roll` lets the app roll its home by itself and writes `Documents/meter.txt`: old and new in turns, twice each, in the simulator: 22 and 20 late frames, 4.1 and 3.4 s together, the worst 0.6 s, before; 1 and 6, 0.03 and 0.2 s together, the worst 33 ms, after.
- Good to know about `UICollectionView` (iOS 27.2): cells that tell their own height while the page moves can end in "stuck in a recursive layout loop", which ends the app (87 and 87.33 in turns). Content of a cell near the screen's edge moves out of the safe area by itself: `ignoresSafeArea`.
- 待真机: 2x and the smoothness of the home on the phone, the swipe.

### The owner's list of 24 December

- The hero of the home and of a server melts into the page, light or dark: the picture goes out of focus by and by (`Haze`) and over into the page's own ground (`HeroCell.melt`); words and buttons take the page's colours, and white or grey lettering is turned round on a light page (`Lettering`).
- Pictures of our own matching: a wide card has the film's lettering on it, as media servers have it in theirs (`Artwork.logo`); one of quite another shape than its place stands whole on itself out of focus (`RemoteImage.adapts`); the hero fetches the large picture.
- Folders: the page's ground is there before its content (`wholePage`), it used to open from the middle; the search field is a real one of the system in the page (`PageSearch`; in the navigation bar it slid in without its bed, which came at the end like a flash); holding a folder or a film offers 测速.
- Soft edges at the top and bottom of every list of ours (`softEdges`): SwiftUI's `scrollEdgeEffectStyle` doesn't reach them.
- The small player's bed goes together with its content (`MiniPlace.leave`).
- The test films on the phone are gone. `devicectl device copy to … --remove-existing-content` empties the app's whole container and not the folder named: never use it on a phone.
- Waiting: the home and a server's page show the places of what comes, in the same board and with the same sizes as the real rows (`BoardRow(waiting:)`, `HeroBones`), and the content fades in there. The layout inside that fade must not be animated: cards and the hero's picture grew out of a corner. Seen frame by frame with a hanging Jellyfin, with and without 继续观看, light and dark.
- Found on the way: after folding or turning the hero could be blank (the cell that came had been placed far away and nobody placed it again); cards beside a bar at the side lay over the one before them, because `ignoresSafeArea` doesn't hold in a hosted cell (`ShelfView` puts them at the cell's corner).
- The HDR mark: plain words below the buttons at the upper right, for 2.6 s.
- Many requests to one Jellyfin or Emby at the same time share one sign-in: each new sign-in ended the token of the one before. Since v0.1.0 that is main's own (`mbSignIn`).

## iPhone Duo (24 December)

`UITests/DuoTests` opens, folds and turns the simulator by itself: it offers the input service that the simulated hinge listens to, as Device Hub does. Only on a simulator of that model, elsewhere the tests are skipped.

- What was wrong before: closing the phone on a table with the player open never came to an end (a layout that moved what it was measured by), cards wider than the outer screen, music cut off on it, the inner screen kept on its side after a film had been turned.
- `requestGeometryUpdate` on the outer screen also holds the inner one, however the phone is held then (iOS 27.2). There the supported orientations alone turn the film.
- The home and a server's page (`KitBoard`, `HeroStage`): the picture goes under the side bar, the words and the dots keep to the half before the fold, tiles stand in even columns. Their words are laid out again when the page's shape changes (`HeroStage.Look`); before, turning any phone left them with the old margins.
- Seen in `DuoTests`: the player, its cards, music, the home, a server's page, folders and a sheet in every pose; the wall, a film, live TV, 我的, settings and matching closed, open, like a book and upright, in English and dark.
- 待真机: Split View on both sides, Picture in Picture docked above, the inner camera while it is on, how folding feels while a film plays.

## The code of v0.1.0

- Sign-in: main's is kept. It lacks one case: everybody who waited for a sign-in that failed tries again for himself, one after the other (12 requests, 12 wrong passwords, 12 timeouts). On iOS they take its answer (`internal/vfs/hostlogin.go`, two lines in `mbSignIn`); on the desktop nothing is changed.
- Gone, because main has it: our `embyid_*.go` and the older `hostlogin.go`.
- A server's home comes in parts (`MediaServers.refresh`, `fill`, `refreshContinue`): the top, then the newest of the other libraries and the sizes; after playing only 继续观看 and 接下来. `Tests/ServerTests.testHomeComesWhole`.
- The server hears of a pause, of going on and of the end at once; the device is called iPhone or iPad with an id of its own (`UITests/LibraryTests.testServerHearsOfPause`, against Jellyfin's own `/Sessions`). Streams carry the app's name (`HostMedia.headers`).
- Subtitles beside a film on a server: the app's own way stays (`HostSideSubtitles`); main's `addServerSubs` belongs to `PlayMedia`, which iOS doesn't use. Downloads take main's.
- The backend's playlist isn't used, the queue is the app's; `HostSetQueue` tells it only whether something follows, for skipping the credits.
- New in the app: 自定义数据源, 自动播放下一个, 歌曲播完后, comments from ASS files and from files next to the film; 移除匹配 is the backend's `MetaCancel`.
- A whole show matched by hand made its page wait for every episode, one after the other. The page goes after the first, the others follow, four at a time.
- Not in the app: volume leveling, A-B loop, the player's keys, the subtitle sync (its engine is a program of its own), the desktop's playlist card, the agent's remote control.

- The release is stripped of its debug map: it named every folder of the Mac it was built on, with the account's name. `scripts/build-ipa.sh` now refuses an app with the home folder or that name in it. The Go part has the app's own version (`MARKETING_VERSION`).

## 抽片 and the film's page (24 December, the owner's wishes)

- 抽片 (`Features/Home/FilmPull.swift`): pulling the home down draws a strip of film with posters of the library out of the top; let go, it runs and stops at one, unseen ones first: play, its page, or again. The pull refreshes, too. The strip is moved by a display link; `KitBoard.film` hands it the finger. VoiceOver has both as actions of the page. `LookTests.testFilmPull`.
- The film's page begins at the leading edge, on a phone, too; only an album stands in the middle under its cover (`DetailLayout.centered`). 播放 and the round buttons stand in one line (`ActionRow`), 从头播放 is in the menu. Version, sound and subtitles are icons in the badges' line (`SpecRow`), filled once something was chosen. The ratings are under the title, each behind a mark drawn in one tone (`ScoreMark`). Facts two by two. Media information is one panel of four lines however many tracks there are; a press shows them all (`MediaInfoSection`). `LookTests.testDetailPage`.
- Ratings are the server's or the match's own and the critics'. IMDb's (from its daily file) and Bangumi's were tried and left out.
- 播放 stands still from the first moment: the places of picture, title, facts and ratings are kept while a match is looked for (`awaitsArt`, `LookTests.testPlayStandsStill`). The page follows only whether matching runs (`MetaStore.isRunning`), not each film that is matched: drawn anew, an open menu lost the finger.
- Lettering: a title in words isn't replaced by its lettering any more while one looks at it. The place stays empty for up to 2.5 s; after that the words come and stay for this visit (`TitleLogo`).

## 欢迎引导 (24 December)

`Features/Guide`, after the desktop's `Onboarding.tsx`: 欢迎, 外观, 账户, 添加媒体服务器, 准备就绪. `UITests/GuideTests`, `testlab/guide-test.sh` for signing in to a cloud account.

- It comes while the backend says `onboarding: pending`. Versions before it left "pending" behind on every phone: who has data and never saw the guide is marked done (`Guide.begin`); one that was broken off comes again (`guideBegan` in UserDefaults).
- The app's own pages are made behind the last step, so that no empty home shows; until then only the guide exists.
- The steps lie in a scroll view of UIKit (`GuidePager`): SwiftUI's paging one stands between two pages after the phone was turned (iOS 27.2).
- Good to know: for some tenths of a second around the end of a sheet the simulator's screen shows nothing new though the app goes on drawing; a movement begun then is lost. What was added in a sheet comes 0.4 s after `onDismiss`.
- A server that was added doesn't lead on by itself, as on the desktop: another one can follow. An account does.
- 待真机: how the swipe feels, the moment after a sheet, VoiceOver's reading order.

## On main for v0.2.0 (25 December)

- `ios/backend/mygo/nowplaying.go` stands in for mygo's media controls, which main uses on Windows; `winx_ios.go` got `SmoothPage`. `golang.org/x/net` came in with main's proxy package.
- Main's network proxy setting: iOS has no page for it and follows the phone. `start.go` takes back what a desktop's configuration brought along, the import too.
- Traditional Chinese: a PC of the same account can set it. The app's screens are in Simplified Chinese then (`Language.Code(setting:)`), and the setting stays the PC's; film data and the backend's own messages are in Traditional.
- 翻译字幕 goes into the interface's language until another is chosen, as in main.
- Pictures are in `Listing.images`, never among the entries (`ServerTests.testPicturesStayOut`). Not in the app: pictures, stills, live subtitles, lyrics, the desktop's page of extensions.
- Data of v0.1.0 (schema 19) opened by this version in a simulator: servers, history, watched, matches, the translation's data and the moved download folder are all there, schema 20.

- FTP after a change of network or a suspension: the pool kept its idle, closed connections, and a folder that got two of them said that the connection failed. They leave the pool at once now (`hostdrop.go`, `TestDropConnectionsFTP`).
- `LookTests.testPlayStandsStill`, `LibraryTests.testOtherAddresses` and `testMatchShowByHand` need Bangumi: while it doesn't answer, a file's search ends after some 17 s without a match, as in v0.1.0. The unit tests take the lab's SMB away for a while: never run them beside the UI tests.

## Caught up with 0.2.0 (`ios-v0.2.1`, 25 December)

- Traditional Chinese (Taiwan) is the third column of every table: the desktop's words come from `zh-TW.ts` by `gen-strings.mjs`, the app's own are in its files. The phone's language decides at the first start (`zh-Hant`, `zh-TW`, `zh-HK`), and the backend hears it before it makes the first settings (`i18n.HostTag`), so that subtitles and film data start in Traditional, too.
- Pictures (`Features/Pictures`): in a folder after its films, as lines or close together. The viewer is UIKit: it grows out of the small copy, pages, zooms to eight points a pixel, turns, shares; iOS decodes from the whole file (`HostPicture` says where to read it), HDR stays HDR. Small copies of the usual formats are the backend's, of the others (HEIC, AVIF, RAW …) iOS's own from the whole file. JPEG XR isn't read.
- Stills: a row below the people on every film's page, found as on the desktop.
- Lyrics (`Features/Player/Lyrics.swift`): in the cover's place while there are some, the cover small beside the title; the button beside AirPlay is the setting 显示歌词. The lines move one after the other as on the desktop, without its blur.
- Not taken over: the record player look of the music screen, the screen's brightness beside a picture.
- `UITests/CatchUpTests`. 待真机: HDR photos, how the viewer feels under the finger, very large photos.

## On 0.2.1 of the desktop (26 December)

- The user's own refresh (home, library) reads servers that aren't due yet (`LibraryStore.scan(byUser:)`, `RescanAllSources`); a launch leaves them out. Limits for requests, the time of the next reading and the order of the desktop's sidebar have no page here; the phone keeps them (`ServerTests.testKeepsWhatAPCSet`).
- SMB: main counts a server's credits, and takes an encrypted connection that is lost again and again for a server that stands fewer. The phone ends its connections itself after a change of network: once is no sign (`TestDropConnectionsKeepsSpeed`).
- `PlaybackProofTests.testPlaysWhileBrowsing`: folders read while a large film plays and is moved about in.

## Apple TV

tvOS 26 or later, on the code of the iOS app. What is left out is named at the end.

- The backend is the iOS one: `GOOS=ios` with the SDK and triple of tvOS. libass and the engine's package have slices for tvOS and its simulator. `ios/Shared` belongs to both apps.
- The shell (`TV/Shell`): the system's sidebar with 搜索, 首页, 我的, 媒体库, 日历, IPTV, 设置 and the pinned folders. Its pages don't hear `onAppear` or `task` again when they come back: `OpenPage.swift` tells them (`whenOpen`, `onCovered`, `\.isOpenPage`). A press to the left on any page goes into the sidebar and nobody hears it; `takesLeft` keeps it where a page needs it. Pages above a tab's first one stand without the sidebar (`opened()`).
- 首页: suggestions over the whole screen, which turn by themselves, then 继续观看, 接下来, the libraries and the favourites. A card whose film is found while one stands on it becomes another one: `Rail` hands the focus to the card in its place.
- Pages of one work (`TV/Features/Detail`): films, series, episodes and collections of Jellyfin, Emby and Plex, films and shows made of files, people, the match (search, by hand, taken away). Their logic is `Shared/Core/Detail`.
- 媒体库 (`TV/Features/Files`): cards of every server with its state and speed (asked by listing its first folder: every five minutes, after 15 s when it didn't answer, never while a film plays), order, edit, remove; adding one from the network, by kind, or from a phone. The form shows every part of an address at once (host, port, HTTPS, certificate, path, SFTP's key). A failed test says why, with the technical words under it. Plex signs in with a code, Jellyfin also by Quick Connect (`internal/vfs/quickconnect.go`): its token stands where an API key does. Folders as a list with a panel or as a wall, filter, sort, 返回到 behind a long press.
- 用手机设置 (`TV/Features/Phone`, `internal/phonelink`, `internal/service/phone_ios.go`): a code in the guide, in 添加媒体来源 and in 账号与同步 opens a page on any phone in the home network, which adds servers and signs in to an account. The remote can do all of it as well. What is said is sealed with a key that is only in the code. Plex and the cloud drives have codes of their own.
- 搜索: the system's page over `Shared/Core/Library/Search`; `SearchOthers` adds channels and settings, `SettingsIndex.missing` names the rows a television hasn't.
- 设置 (`TV/Features/Settings`): every page is a `SettingsFrame`, rows at the right, a picture or a preview at the left that stands still. Rows know when the search leads to them (`Router.openSetting`, `.setting(key)`). Links for a browser are codes.
- Accounts (`TV/Features/Account`): everything done in steps is a `Flow` over the page with a `Router` of its own. 谁在观看 at the start with more than one account. On leaving: position and settings are written, the keeper keeps them, then the sync, then the keeper once more for what the sync brought.
- IPTV (`TV/Features/Live`): a wall, the guide (`GuideGrid`, UIKit: only the rows on the screen exist, all share one place in time), a channel's days, a programme, search, playlists. Tried with 12,000 channels in 70 groups: never a `focusSection` around so many cards, the focus takes seconds for each step then.
- Music (`TV/Features/Music`): albums, artists, playlists, the page of what plays with words and queue. It goes on under the pages and has a tab of its own meanwhile, the last one: when a tab moves, the system makes its page anew.
- Pictures (`TV/Features/Pictures`): a wall, a viewer with nearness, turning, a slide show, the short film of a Live Photo, stills on the pages of films and shows.
- The home screen above the apps (`TVShelf`, `TV/Data/Shelf.swift`): the suggestions of 首页. The app writes titles, places and pictures into the keychain it shares with the extension, at once when it is left. Story, year and cast are the system's to write, which it does only after a touch. What is shown out of focus in the app isn't there.
- The player (`TV/Player`): `PlayerRemote` holds what the remote does; panels in `Panels`, 章节 and 剧集 below the line, comments, channels, intro, credits and next episode. Its logic is `Shared/Player`.
- 截图 (`TV/Player/Shots.swift`): the film's own picture without subtitles and controls. A code leads any phone in the home network to all pictures since the app's start. They are deleted at the next start.
- The ring of the remote: while a film is paused or a place is looked for, a finger going round it moves the place, a minute for a slow turn (a sixtieth of a film shorter than an hour, 10 s at least) and up to three times that for a quick one. `TouchSurface` reads where the finger is (GameController), `RingTurn` tells a turn from a swipe and a press. Until that is known the swipe waits; it loses nothing. `-finger` moves a finger in the simulator.
- The wheel on the line is the system's own, `AVWheelScrubberView`, a private class of AVKit: a store may refuse an app for it. Where it is missing, one drawn to its measures is shown (`JogWheel`).
- A finger that is put down on the right side of the surface and lies there for half a second plays faster (`RestingFinger`) until it is lifted. Not while paused, searching, in a panel or for channels.
- 匹配内容: while the television changes its mode the screen is black (`DisplaySwitch`, `Curtain`), before a film until its first picture and the end of the change, after it until the page can stay. From film to film the mode is kept (`stop(keepsDisplay:)`), so the next episode of the same kind costs none. `-modeswitch <s>` pretends such a television.
- What lies on the picture is the system's glass, each button's alone: a `GlassEffectContainer` shifts it under a button that grows.
- An app may write only to Caches, and the system may empty that whenever the app isn't running: `TV/Data/Keeper.swift` keeps what nobody can make again.
- Films the engine decodes itself: its clock ran on while a read hung, with a picture that stood still. `holdIfStarved` stops it until the read is back; on both systems.
- With the focus nowhere 返回 would leave the app: `keepsFocus()` gives it back when what had it is gone. A page covered by another is `disabled`, or a keyboard that goes away may give the focus to it.
- `/thumb/image`: a request that is broken off is refused by the backend for ten minutes. `ImageStore` lets those that have begun end (`PicturesTests`).
- Tests: `TVTests`, `TVUITests` (with the remote). The simulator of tvOS 26.0 draws every Chinese character as a box, in Apple's own settings as well: its font is an empty one. Under XCTest the Swift of tvOS 26 ends the process when an object of the main actor goes outside a task: tests of models `keep` them. `PhoneTests` plays the phone with the page's own library; its part with an account runs by `testlab/guide-test.sh`. `SessionTests/testBackgroundWithSound` of the engine's package is written for the iPhone.
- Not there: downloads and the files of the device, a search for updates, tickets, picture in picture and AirPlay, subtitle and comment files of the device, pictures of one's own for 自定义信息, a server's chapters, catch-up of channels. Not in its settings: light and dark, the accent, the bar's style, gestures, background sound, the configuration as a file.
- Known: a wrong SMB password says only 连接失败 with some servers. A television that always gets HDR while 匹配内容 is off may be served SDR.

## Cloud drives

The drives are opened in the app (`internal/clouddrive`), without OpenList. The desktop keeps OpenList.

- To the app a drive stays a WebDAV server at `quark-….drive.invalid`; `drives.Inside` answers for it. History, scraping, downloads, search and the home page know nothing of it. Read only: nothing is written to a drive, so it can't hold a cloud account.
- 夸克 and UC: a code (`uop.quark.cn`, `api.open.uc.cn`) or, on the phone, the drive's own page for phones, which posts a ticket. The sign-in is in `data/drives/signins.json`, nowhere else: not in the state, an export, the account sync or a log.
- 115: a code only, signed in as a kind of device few people use (`SignInAs`). On the phone the code can be saved to Photos, from where 115's app reads it. Links are bound to the user agent; 500 ms between questions.
- 百度: its page asks to allow OpenList, whose service (`api.oplist.org`, as on the desktop) turns the answer into tokens and renews them.
- 迅雷 and PikPak are one service (`xbase.go`): a code (`/v1/auth/device/code`), no password. 迅雷's is read by its app only; PikPak's is a page, which the phone opens in the app (`SFSafariViewController`: Google's sign-in works there). A code nobody confirmed runs out by our clock, the service never says so.
- 天翼 as its app for televisions speaks (`tianyi.go`): the code is a page for phones, too. 123 (`pan123.go`): the code is read by 123's app or WeChat; its token can't be renewed, and one signs in again when it ends.
- 阿里 (`aliyun.go`) goes through OpenList's service as on the desktop (`oplist.go`, shared with 百度), by a code of the drive's app, and shows 资源库; the choice of 备份文件 is the desktop's only. It may allow one connection to files at once: when it refuses another, the one read from longest ago is closed, and whoever reads it goes on with a new one.
- Nobody of us has an account with any of them: what comes after a real confirmation has only been tried against look-alikes (`internal/clouddrive/*_test.go`, the lab).
- A film is read over one connection from where it begins to its end, at most two at once (`internal/vfs/hostdrive.go`). It goes on with a new link after a break. A folder is asked for at most every 20 s. The covers of folders (`FolderCovers`) give way to a folder that is opened, one look at a time: on 123 and 115, whose questions keep a distance, it took over 4 s otherwise, now about 1 s in the lab.
- Kinds only the desktop opens say so.
- `lab.sh start drives`: a look-alike of the services over the lab's films, with links that run out, breaks and signing out (`/control`). Tests: `DriveTests` , `internal/clouddrive`, `hostdrive_test.go`.
- Never tried with a real account: everything after a code was scanned or a number confirmed. UC's address in the code comes from no page of theirs.
- With a real account: the page on the phone; a film of 20 GB or more, its start and jumps; whether one connection is fast enough for it (the desktop's OpenList uses three); ten minutes in the background, paused; the next day; a download; whether the sign-in on the computer lives on beside it.

## 飞牛影视, Trakt, Bangumi, 日历, 自定义刮削源, 模糊成人海报 (28 December)

The Go side is the desktop's, from v0.2.3.

- 飞牛影视 is a media server like the others (`ServerKind.feiniu`): add, edit, wall, films, shows, playing, what was watched. A server that came from the computer shows as what it is. It sorts by name, added, premiere and rating only: other orders aren't offered.
- Its films come through the gateway at an address without an extension. The backend takes a film whose tracks are all sound for music, and left it out of Trakt and of skipping: `PlayerSession.report` names the picture's track, too.
- Trakt and Bangumi (`Shared/Core/Account/WatchAccount.swift`, a page each under 账户): Trakt by a code; Bangumi by an access token. State, sign-out, the switch for media servers. What is played is recorded by the backend from the player's state. The sign-ins are the backend's files (`accounts/<id>/trakt|bangumi`), they stay there.
- 日历 (`Shared/Core/Library/CalendarStore.swift`): the week, 在看 for somebody signed in to Bangumi, a show's page with its episodes, playing what is here. In 我的 a row of today's; `myplayergo://calendar`.
- 自定义刮削源 (`Shared/Core/Settings/OwnSources.swift`): below the usual ones in 资料来源: add, test, edit, switch, order, remove. One that refuses isn't kept. They can be picked in 修正匹配, whose search asks them too when no source is chosen, as on the desktop.
- 模糊成人海报 (`Shared/Design/Veil.swift`): pictures whose address the backend marked are shown out of focus in `RemoteImage` and the home page's large pictures; a film's own page (`DetailPage`) shows them as they are. Tickets and the picture on the lock screen aren't blurred.
- `lab.sh start online`: look-alikes of 飞牛影视, Trakt, Bangumi and a source of one's own (`testlab/cmd/onlinelab`); `HostOnlineLab` points the backend at them; only `DebugSetup` calls it, and it takes an address of this computer only. Tests: `FeiniuTests`, `WatchingTests`, `CalendarTests`, `OwnSourceTests` .
- Never tried with a real account, a real 飞牛 server or MetaTube: any of it.

## On v0.2.4 of the desktop (29 December)

- Merged without conflicts; the types are generated anew. What a PC set and the phone doesn't show stays (`ServerTests.testKeepsWhatAPCSet`): that needs the generated types to know every setting, so `gen-api.sh` after each merge.
- Emby's play session (#60) is made where it is reported, so the phone has it, too (`TestHostReportsWithASession`).
- 资料存到影片旁 is never done by the phone, even when the configuration of a PC that has it on is imported (`newNfoQueue`).
- A subtitle of a media server may have 128 MB here, 256 on a PC: read by the engine and by libass it takes seven times its size for a moment.
- Not on the phone: the server's own previews over the progress bar.

## After v0.2.4 (30 December)

- A Blu-ray folder of a file server is asked for as a folder and comes whole (`DiscDownloadTests`: downloaded, opened with the server gone, deleted).
- Downloads are offered only for the kinds of server the backend downloads from (`ServerKind.downloads`), on every page and in every menu: not for 飞牛影视. `DownloadTests.testOffersWhatTheBackendTakes` asks the backend about each kind and fails when the list falls behind.
- iOS’s own progress of the downloads (`DownloadRound`): in bytes, what is finished stays in the sum, whole and a success only when all of it is here; else it says 已暂停 or 下载失败. What iOS stopped is remembered until it goes on; what the user pauses stays paused. Tested with a stand-in for iOS’s task; the lock screen and the bytes in the background are 待真机.
- The history and 我的 try the pictures of a media server’s item one after the other (`HistoryLook.pictures`, `showPictures`): an episode’s still first, then backdrop, thumb and poster, at last its show’s. Emby and Jellyfin have no backdrop for an episode: all of them were grey. Where a picture was found is remembered while the app runs.
- An export without passwords holds no sign-in inside an address (`SignedAddress`): name:password@, tokens and signatures among the parameters, also in an address inside another. Records that couldn’t play without it are left out, with their ids in the favourites and 看过; servers stay and ask for their login. A login in a path itself (`/user/password/1.ts`) can’t be told from folders.
- 日历 has the desktop’s 显示范围 (the setting `calendarHide`; the last region shown can’t be switched off, what is watched stays; 今天 in 我的 follows it) and 排列方式: in parts, or a day in one grid by time (`Preferences.calendarByTime`). The filter’s icon doesn’t change with the regions: a new one closes the menu under the finger.
- 设置 › 关于 › 检查更新 (`AppUpdate`, `internal/update/iosfeed.go`, `HostUpdateLook`): the newest published release that has `MyPlayerGO-<version>-ios-arm64-unsigned.ipa`, not the newest tag. By hand only; it shows the notes and leads to the release’s page. `MPG_UPDATE_FEED` in the environment has the tests ask a server of their own. A release for iOS needs that file name exactly, or phones don’t hear of it.
- A download is of the version picked on the film’s page: its `streamUrl` and size (`ServerFilmModel.download`); the page shows that one’s state (`DownloadItem.version`, empty for older ones), and 下载 plays that copy. Needs the Go side that keeps versions apart; until then the field is empty and all is as before.
- Another account while folders are read (`LibraryStore.era`): what was found for the one before is dropped, not shown and not kept, and the new one’s folders are read at once instead of after it (`SwitchAccountTests`).
- 显示刮削后的片名 off: files go by their whole name on every page and in the player (`rawName`, `shownTitle` in `Shared/Core/Library/ShownTitle.swift`, the one place that decides it). Shows go by their folder. Playback and the history still get the tidy title.
- A show's card matches all of the show again: its folders whole, files that lie in none by themselves (`Work.toRescrape`). Which episode a show goes on with is asked when it is played (`AppModel.next`, `ShowTests`), so the home page's large picture follows what was watched.
- What was played and has no picture anywhere gets one out of the film (`FilmFrames`, `MediaProbe.still`): a keyframe near the place it was left at, a scene of the first half when it is over, a later one when that is black. Only for what is in sight, one at a time, never beside a film that plays, not over cellular; kept with the other pictures in the caches and made again when one went on by more than a minute. In the history, 我的, 继续观看 and on a file's own page. `FilmFrameTests` takes one from every kind of file server. Dolby Vision Profile 5 needs the engine's part `DolbyVisionStillReshaping`, off by default there; the preview while one searches comes from it too, no longer from the system's own layer. 待真机: how fast that is, the simulator plays no Profile 5. After a change of the engine's traits Xcode builds on with the old ones: remove `Build/Intermediates.noindex/XCBuildData` of the build folder, and look for `DolbyVisionStillConverter` in `AetherEngine.o`.
- Up from a folder deep down in one go (`Router.climb`, `Route.climb`, `BrowserModel.above`): the folder's name in the bar opens the folders above it, as the system's 文件 does. One that is open is shown as it was left; one that isn't (a pinned folder deep down) opens. `PathTests`.
- The opacity of subtitle text (`textOpacity`), as the desktop has it: letters, outline and shadow fade as one, the box not (`SubtitleFadeTests`).
- HTTPS switched on or off in a server's form takes the usual port of the other with it.

## The player after v0.2.4 (30 December)

- The round button a card grew out of stood behind the card in the glass style: glass doesn't follow `opacity`. It goes with `playerHidden(_:isSudden:)`, in the moment the card takes its place. `PlayerCardTests.testGlassButtonGoesIntoItsCard` looks for its edge beside the card's corner.
- On a phone's side the two columns of the subtitle card scroll each by itself (`CardColumn`), as far as the card is high. `PlayerCardTests.testSubtitleColumnsScrollApart`.
- Coming back from the background. What the simulator and the phone's logs of 23 December say: leaving pauses the film, and 15 s later the engine lets go of a paused one (`#127`, `#597` in its log); then the return always opened it again (`needsForegroundVideoRestore`). Within the 15 s it was still there. With the small window opening by itself and the phone being locked it went at once, because it still played. Now a paused film is kept (`retainsVideoPipelineWhenBackgrounded`, not for a channel), and `checkAfterReturn` opens it again only if it failed, its server on the phone is gone, the system's media services were reset, or nothing comes and nothing moves for 8 s after play. It says in the log what it did (category `return`).
- Good to know: `reloadAtCurrentPosition` with nothing but another `autoplay` builds nothing for a session that is there. A film that had played, was paused and lost its server stayed dead for that reason.
- A film asked for by address (Jellyfin, Emby, Plex) starts from nothing in the engine when it is opened again: hence 0:00 and the full line. What is known of the film stays until it is open (`syncFilm`); a length that isn't known is 「–:––」 and the line is empty.
- The play button stays while something is waited for, with the ring around it, and what is pressed holds, also before the engine has anything (`PlayerSession.togglePlayPause`).
- The lettering in the title's place is held by the session (`lettering`): iOS empties the memory of pictures while the app is away, and the way without it drew it 6 points high instead of 31.
- Tests: `SessionTests` in the package, `PlayerReturnTests`, `SwitchingTests.testM`, `testN`. 待真机: a real suspension (minutes, hours, over a lock), whether iOS ends the app more often now that it keeps a paused film in memory, how soon the first picture is there.
- The speed of the net was AVPlayer's own figure (`observedBitrate`): how fast it takes the film from the engine's server on the phone, which goes at hundreds of MB/s. Now the bytes the engine got from the source count, as the mean of 3 s (12 s while the film waits). Only an HLS stream that AVPlayer asks for itself has AVPlayer's count. For a share what Go fetched counts and nothing else: before, a film out of the cache showed how fast the cache is read. What the engine reads beside the film (subtitles ahead of time, stills) isn't in it. `NetworkTests.testSpeedIsTheNetworks`, `PlaybackProofTests.testSpeedOnTheScreen`, with servers held to a known speed.

## v0.2.5 (30 and 31 December)

- Found by the full run on the iPad: a connection test started from the keyboard wrote its result below the fold of the low sheet. `ServerEditor` scrolls to it now.

## On main after v0.2.5 (31 December)

- `.strm` files of a share or on the phone play from the address in them (`resolveStrm`, then `hostMedia` as a "url" with what the file says to send); subtitles beside them, the history and the place are the file's own. Only HTTP(S): the engine has no RTSP or RTMP, and the message says so. No size, download, speed test or still of them (`MediaItem.isPointer`). The lab has some in 测试/STRM (`make-media.sh`), `StrmTests` in both targets.
- Settings of the desktop that iOS doesn't show (VR, the player's window, a click pauses) stay in the account: `lines-test.sh`. `upgrade-test.sh` puts the new app over the one before, with a PC of the version before on the account.
- Live TV follows a change of programme at the full minute (`LiveTime.untilTick`).
- A page that is drawn anew with an animation while one of its menus is open can leave an old tick in it. Clocks belong into the part that shows them (`DayParts` of the calendar).
- Season 0 with an episode is a special, without one nothing is known (`Works.isSpecial`, `MatchModel.numbers`). Specials stand after the seasons; one that was seen doesn't count for the next episode (`AppModel.next`). A name says so by `S00E01` or by its folder (`SpecialsMatchTests`, with a TMDB of its own). A match from before, as S01E01, stays until the show is matched again (重新刮削). A search for "S00E01" still finds every first episode.
- What a cloud drive says of a film it refuses stands behind 连接失败 on iOS; the desktop says 网盘返回 (`drives.Words` knows OpenList's errors only).
- 防止 HDR 字幕过亮 counts over an HDR film alone, and for text, pictures (PGS, VobSub) and scripts alike, as a share of light as on the desktop (`SubtitleInput.light`, `SubtitleLightTests`). Before, it darkened our own text over every film. In the small window the engine draws the subtitles, without it. Its brightness on an HDR screen wasn't measured.
- Emby's films in several parts (`MSItem.parts`): iOS has no page for them. The film opens and plays its first part, as before; `HostPlay` doesn't ask `withParts`, so nothing follows at its end. `lab.sh start parts` stands before Emby with such a film (`MoviePartsTests` in both targets).

## Open

- A tap at the very edge of the screen beside a wide card doesn't close it: the card's scroll view reaches into the safe area there.

- Fixed after v0.2.2 (issue 62): a folder picked in 这台设备 or on the 欢迎页 was played as a film. `fileImporter` sets `isPresented` to false before it hands over what was picked: what the picker is for never hangs on that binding. `SourcesTests.testPicksAFolder…` go through the system's picker.

- `LiveTests/testPlays` on a phone waits up to four minutes and fails in about one of three runs since the tabs are UIKit's (never in six runs before): the fading of the list's refresh ring under the open player doesn't end, and XCTest waits for it. The app is idle meanwhile (seen with `lldb` and `sample`), nothing of it shows.
- The interface tests know the iPad since v0.2.5 (`UITests/Support.swift`: `tab`, `inBar`, `empty`; its low sheets, its picker for files). A wait that fails leaves a picture `MISSED <file> <line>.png` beside the others.
- In the small window the software player draws ASS lines with their codes (engine); films that AVPlayer plays have them cleaned by the engine.
- A film whose sound ends before its picture doesn't go on when it is opened or continued after that point: the engine's audio bridge gets no packet (`muxerFailed`, AE#396), then the software player stands still at the first frame without an error. Seen on the iPhone (23 December) with `音频/TrueHD Atmos 7.1.mkv`, whose sound is only 6.4 s of 60; `DTS-HD MA 7.1` (37.5 s) and `DTS X 7.1.4` (6.4 s) are made the same way. Copies with sound to the end: `phone/音频` in the lab.
- When the account's file in the cloud was lost and written anew, the phone says 账户密码 未设置: it has to be set again. `AccountTests/testPages` expects an account with a password and fails after that scene.

- Emby and Jellyfin over HTTP: the engine goes on trying for 64 s when a server answers 429.
- 加入媒体库 of Jellyfin and Emby is the day in Greenwich: `dateOnly` in `internal/vfs/emby_detail.go` cuts the server's UTC time (shared with the desktop). On iOS `ServerFacts` could write `item.dateCreated` as a local day instead.
- A Keychain key around the backend's data.
- Not looked at: the small iPhone lying down, large text on the iPad, the pointer, single frames of the transitions; TVmaze when matching by hand.
- Shared with the desktop and still wrong there: who waited for a sign-in that failed tries again, one after the other.
- Infuse has and we don't: widgets, Spotlight and Shortcuts, collections and people for files, a choice of posters, trailers.
