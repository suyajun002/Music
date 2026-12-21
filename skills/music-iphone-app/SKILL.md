---
name: music-iphone-app
description: >
  用户要把抖音链接变成 iPhone 上能播放的本地视频（无水印下载、离线保存、锁屏与后台播放），
  或要在这个 App 上继续开发（改界面、改取流、换图标、重新装到真机、签名过期重装）时使用。
  同时涵盖「不打开 Xcode GUI，从命令行构建并安装 iOS App 到真机」的通用流程。
  YouTube 那条走 Apify 的现成 actor（REST 调用，不是自己实现下载器）。
  纯工程实现（Swift + 系统框架），app 内不调用任何模型。
  也涵盖「把手机里已下载的音乐批量转 MP3、按长度拆分、写入歌曲名」的可复用工具 `scripts/phonemusic`，
  以及「歌词和声音对不齐 / 滚动快一行」的版本审计工具 `scripts/lyrics_audit.py`。
triggers:
  - 抖音转视频/抖音下载到手机/抖音链接变成本地视频/手机上播放抖音
  - Music App/抖音转MP3 App/抖音 App 改一下/继续开发 Music iOS App
  - YouTube 链接转 mp3/YouTube 下载音频/粘 YouTube 链接到 App/配 Apify token
  - 装到 iPhone/安装到真机/签名过期/重新安装 App
  - 命令行构建 iOS App/devicectl 安装/信任开发者证书
  - 手机里下载好的音乐转 MP3/批量转 MP3/长音频拆分/给歌曲写歌曲名/写 ID3 标签
  - 歌词不同步/歌词滚动快一行/歌词比声音早/歌词偏移校准/审计歌词版本/查歌词是哪来的
  - 歌曲声音忽大忽小/音量不一致/音量均衡/响度归一化/LUFS/ReplayGain
---

# Music：抖音 / YouTube → iPhone 本地媒体 App

把抖音分享链接变成手机上能播的本地视频（App 自己解析、下载无水印 MP4、存沙盒、离线播放，锁屏与后台继续出声），把 YouTube 链接变成 mp3（交给 Apify 上的 actor 代跑，见「YouTube → 音频（Apify）」）。粘链接时按域名**自动认来源**，两条链路后面共用队列、进度、资料库、续播。不依赖 Mac、不依赖自己的服务器；YouTube 那条要花钱（约 ¥0.5/首）。

> 本文件是公开副本，已脱敏：团队 ID / bundle id / 设备 UDID / 远端主机等个人值一律写成占位符（`<TEAM_ID>` / `<BUNDLE_ID>` / `<UDID>` / `<REMOTE_HOST>` 等），真实值只放在本机 `~/.config/d2m/env`，不要提交回仓库。正文里的路径均相对仓库根目录 `~/MusicApp`。

## 何时用

- 用户要「抖音链接 → 手机能听/能看」，或「YouTube 链接 → 手机上一首 mp3」
- 要改这个 App（界面、取流、图标、签名、重装）；YouTube 那条要改 actor 参数或换 token
- 要把任意 iOS App 从命令行构建并装到真机（见「通用：命令行构建并安装到真机」）
- 要把手机里已下载的音乐批量转 MP3、拆分长音频、给每首写歌曲名

## 项目位置

- App 工程：本机 `~/MusicApp/ios/Music`（SwiftUI，零第三方依赖；**显示名「Music」**，图标淡粉底 + 深莓色音符，见「命名与图标」）
- **公开仓库里的工程文件是清干净的**：`ios/Music/Music.xcodeproj/project.pbxproj` 不含 `DEVELOPMENT_TEAM`，bundle id 是占位值 `com.example.music`。本机装真机的个人值（团队 `<TEAM_ID>`、bundle `<BUNDLE_ID>`）从命令行 / `~/.config/d2m/env` 传入，**不要写回工程文件**（见「本机装真机」）
- 开源仓库：`https://github.com/suyajun002/Music`
- 取流核心：`ios/Music/Music/Services/DouyinExtractor.swift`（抖音）
- 抽流接口与来源路由：`Services/MediaExtracting.swift`（两家共用的协议）、`Models/MediaSource.swift`（按域名认来源）
- YouTube：`Services/YouTubeExtractor.swift`（Apify REST）+ `Services/KeychainStore.swift`（token 存 Keychain）
- 并发闸门：`Services/ConcurrencyGate.swift`（纯 Foundation，可命令行单测）
- 播放：`Services/MediaPlayer.swift` + `Views/VideoSurface.swift`
- 图标源：`design/appicon.svg`（`rsvg-convert` 出 1024 PNG → `Assets.xcassets/AppIcon.appiconset`）
- 早期 Mac agent（已废弃，仅作参考）：`legacy/mac-agent`
- 发布工具：`tools/d2m.sh`（见「发布：tools/d2m.sh」）
- 拉取/转码/拆分/写标签工具：`~/.agents/skills/music-iphone-app/scripts/phonemusic`（Python3；见文末那节）
- 构建产物：`~/MusicApp/build/Build/Products/Debug-iphoneos/Music.app`

## 取流链路（2026-10-15 实测可用）

| 步骤 | 请求 | 关键点 |
|---|---|---|
| 1 抠链接 | 分享文本里第一个 `https://`，去掉结尾中文标点 | 短链 `v.douyin.com` 读 302 Location；ID 取 `modal_id` 或路径最后一段 |
| 2 基础 Cookie | `GET https://www.douyin.com/`（桌面 UA + Referer） | 失败不致命，继续 |
| 3 ttwid | `POST https://ttwid.bytedance.com/ttwid/union/register/`，固定 JSON body（region cn / aid 1768 / service www.ixigua.com） | 无 ttwid 时 share 页退化为壳页；Cookie 池跨域全带 |
| 4 share 页 | `GET https://www.iesdouyin.com/share/video/<id>/`（iPhone UA + Cookie + Referer） | 壳页判定：HTML 必须含 `"aweme_type"`，否则换 `/share/note/<id>/`；解析 `"play_addr":{"uri":"..."`、`images`、`desc` |
| 5 换直链 | `GET https://aweme.snssdk.com/aweme/v1/play/?video_id=<uri>&ratio=<X>&line=0` | 免签名；**必须阻止自动跟随跳转**才能读到 302 的 Location |
| 6 下载 | CDN 直链，带 `Referer: https://www.douyin.com/` | 缺 Referer 直接 403；校验前 64 字节含 `ftyp`；清晰度 1080p → 720p → 540p 回退 |

**坑（都踩过）**

- 图文作品的背景音乐也有 `play_addr`（mp3 域），判定顺序必须先 `images` 再回退视频，否则会当视频去下载并三个清晰度全失败。
- 不要用 `aweme/v1/web/aweme/detail`：需要 UIFID Cookie + a_bogus 签名链，2026-09 起被风控。
- URLSession 默认跟随跳转，会吃掉 Location：要用 `willPerformHTTPRedirection` 返回 `nil` 的 delegate。
- 全程 HTTPS，**不需要** ATS 豁免，也不需要本地网络权限（别多加，省得弹无谓授权）。
- 同一作品重复提交时，先查本地库再决定是否重复下载。
- **CDN 走 chunked、没有 `Content-Length`**：`URLSessionDownloadTask` 的 `totalBytesExpectedToWrite` 会是 `-1`。若进度回调写 `guard expected > 0 else { return }`，进度条会**永远钉在进入下载时的百分比**（表现为「一直 25%，但其实早就下完了」）。必须回退成「已下载 X MB + 不确定进度条」，不要假装一个百分比。
- 进度回调 `urlSession(_:downloadTask:didWriteData:...)` 属于 **`URLSessionDownloadDelegate`**；delegate 类要声明这个协议（只声明 `URLSessionTaskDelegate` 属于碰运气）。
- **`session.download(for:delegate:)` 的任务级 delegate 收不到 `didWriteData`**：2026-10-15 实测数据一路下到 730MB，界面永远停在 25%。进度必须走**会话级 delegate**（`URLSession(configuration:delegate:delegateQueue:)`），这也是后台会话的硬要求。落点：`Services/MediaDownloader.swift`。
- **锁屏/切后台会把下载掐断**：iOS 几秒内挂起 App，正在进行的连接报 `network connection was lost`，并留下半截临时文件。要「不亮屏也能下完」必须用 `URLSessionConfiguration.background(withIdentifier:)`（交给系统 `nsurlsessiond`），并在 AppDelegate 实现 `application(_:handleEventsForBackgroundURLSession:completionHandler:)` 把 completionHandler 交回 URLSession。
- **半截下载会堆满沙盒**：每次被掐断的 `URLSessionDownloadTask` 都在 `tmp/CFNetworkDownload_*.tmp` 留一个文件，实测 25 个、单个最大 730MB、合计 1GB+（App 本体才 2.4MB，用户会在「iPhone 储存空间 → 文稿与数据」看到）。启动时清 `CFNetworkDownload_*`，失败时删目标半成品。
- **盘点沙盒占用**：`xcrun devicectl device info files --device <UDID> --username mobile --domain-type appDataContainer --domain-identifier <bundleID> -r`，比在手机上猜快得多。
- **`devicectl` 安装/启动都要求设备「解锁且唤醒」**：屏幕息屏或锁屏时报 `Unable to launch ... device was not, or could not be, unlocked` 或 `CoreDeviceError 4016 ... CurrentlyAssertableStates = ( )`。没有远程唤醒/按电源键的接口，必须让用户解锁后再执行；别反复重试。
- **手机侧偶发 `The network connection was lost`（-1005）**：2026-10-15 实测同一条 `uri` 在 Mac 上 `curl` 正常返回 206/`video/mp4`，手机却三个清晰度全部 -1005。这是手机到 CDN 边缘节点的问题，**重复试同一个地址没用**：用 `DouyinConfig.lineCandidates = [0,1,2]` 换 `line` 参数命中不同边缘节点，按「清晰度 × 线路」逐个尝试。
- 下载超时别再设 600s：`URLRequest.timeoutInterval` 是**空闲**超时（多久没新数据算超时），设 600 会让卡死的连接原地停十分钟。30s 足够，卡住就换下一条线路。
- `URLSessionConfiguration.waitsForConnectivity = true` 在真机上把每次失败拖到 ~2 分钟才报错，下载器场景不要开。

## 接口变了改哪里

只改 `DouyinExtractor.swift`（`DouyinConfig` 里的 UA / 清晰度候选 / 超时，以及各解析方法）。改完必须重新构建并重装 App。

⚠️ 和 `douyin-skill`（Node CLI）是**两份独立实现**，接口调整时两边都要改，别只改这边。

## YouTube → 音频（Apify）

第二条取流链路，和抖音**完全不是一个套路**：抖音是自己解分享页 + CDN 直连，YouTube 是花钱让 Apify 上的 actor 代跑（YouTube 对自建 IP 封锁很狠，自建不划算）。两边实现同一个 `MediaExtracting` 协议，`ConversionService` 按 `Job.source` 选，UI 不知道有几个来源。

**链路**（actor `lurkapi/youtube-to-mp3-audio-downloader`，REST 直连，不走 SDK）：

1. `POST https://api.apify.com/v2/acts/<actor>/runs?token=<TOKEN>`，body 里传 `url` → 拿 `data.id` 和 `data.defaultDatasetId`
2. `GET /v2/actor-runs/<id>?token=` → `data.status`，`READY`/`RUNNING` 继续等，`SUCCEEDED` 收工，其余算失败（把 `statusMessage` 带进错误里）
3. `GET /v2/datasets/<datasetId>/items?clean=true&format=json&limit=1000&offset=0&token=` → 一条一条 `{videoId,title,duration,audioFileUrl,thumbnailFileUrl,thumbnailYoutubeUrl,status,error}`
4. 直接 HTTP GET `audioFileUrl` 拿 mp3（若 401/403，给它补上 `?token=` 再试一次）

**⚠️ 必须显式指定住宅代理**：`proxyConfiguration: {useApifyProxy: true, apifyProxyGroups: ["RESIDENTIAL"]}`。不写的话 actor 自己会挑机房代理，YouTube 直接封，症状是一律「下载失败」——看起来像 token 或参数错，其实只是代理。这不是可选项。

**钱**：按音频时长计费，`$0.0001785 × 秒 + $0.0193`，均值 **≈$0.068/首（约 ¥0.5）**，一首 1~3 分钟；其中住宅代理流量占账单 68%（$8/GB）。免费计划 $5/月 ≈ 73 首。**失败不计下载费**（只收约 $0.006 的计算费）。已知必失败：直播回放、年龄限制、私享/已删除。所以 App 里含 YouTube 的批量确认框把价格写在脸上，别让用户稀里糊涂花了钱。

- 每条链接**单独开一次 run**（而不是批量一次）：进度和失败各自独立，也套得上现成的 `Job` + `ConcurrencyGate`。代价是每 run 约 $0.009 的固定计算费（约占 13%），量小可以先这么着。
- token 存 **Keychain**（`Services/KeychainStore.swift`，`kSecClassGenericPassword` + `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`，不进备份）。**不要用 `UserDefaults`**：那是明文 plist，会跟着 iTunes/iCloud 备份走。现在是**多 key 池**（`Services/ApifyKeyStore.swift`），设置面板可逐条添加/删除；取流层每一轮现读当前可用 key，改完立即生效、不用重启 App。
- **多 key 自动轮转**（2026-11-17）：`ApifyKeyStore` 在钥匙串里存 JSON 数组（`apify.keys.v2`），首次启动把旧的单条 `apify.token` 迁进数组并删旧条目。每个 key 有 `active / exhausted / invalid` 三态；取流时按添加顺序选第一条 `active`。以下情况**标记当前 key 并自动换下一个**，同一轮用 `Set<UUID>` 保证每个 key 最多试一次：
  - `401` → `invalid`；`402` → `exhausted`
  - `403` 响应体含 `insufficient / balance / credit / payment / billing / quota / usage limit / limit exceeded` 等 → `exhausted`；否则 → `invalid`
  - actor 的 `statusMessage` 明确是余额/额度 → `exhausted`，换 key 重跑（run 已创建也换；普通私享/年龄限制/直播回放**不换**，避免重复计费）
  - `429` 只记原因、**不永久判死**，本轮换下一个；全部试完仍失败就报限流
- 全部 key 都不可用时抛 `YouTubeError.noUsableKey`，文案必须说清「去设置里充值或换一个」，不能静默跳过或退化成「视频下载失败」。设置页「检查全部」会走 `users/me` 验证：成功的 key 恢复为 `active` 并记录账号名，失败的按错误类型标记；网络错误不改变可用状态，避免一次断网把整池 key 判死。
- 视图只能拿 `ApifyKeySummary`（掩码末 4 位 + 账号名 + 状态 + 错误原因），**token 原文不进 View 状态、不进日志、不进错误文案**。轮转日志只打 key 的 UUID 前 8 位和失败类型。
- token 走**查询串**而不是 `Authorization` 头（skill 里脚本是这么通的，换写法得重新验一遍）。代价是 URL 本身带凭证：**别把完整 URL 打进日志**。
- 结果里没 `audioFileUrl` 时要报 `status`/`error` 里的原因（「直播回放不支持」之类），不要笼统说「下载失败」。地址字段另做一道校验：只认 http(s) 绝对地址，空白串/相对地址一律当没给——`URL(string:)` 很宽容，会把空白串变成一个相对 URL，拿到下载器里只会报看不懂的错。
- **封面不要只读 mp3 内嵌图**：这个 actor 产出的 mp3 没有内嵌封面，只用 `AVAssetImageGenerator`/ID3 图会让整批 YouTube 歌曲永远显示占位图。dataset 里的 `thumbnailYoutubeUrl` 可直接 GET（640×480 JPEG）；`thumbnailFileUrl` 是 Apify 文件地址，**必须带 `Authorization: Bearer <token>`**，不带会 403。两条都取不到时再回退 `https://i.ytimg.com/vi/<videoId>/sddefault.jpg` → `hqdefault.jpg`，并检查 JPEG/PNG 魔数，别把 HTML 错误页存成封面。
- **老条目补封面**：按 `MediaItem.id`（YouTube 视频 ID）串行补，只补空封面、不覆盖已有的；连续失败 3 次就停，避免网络不可用时把几十首各等一轮超时。写完封面后如果正是当前播放项，调用播放器的 `refreshArtwork()` 同步锁屏 Now Playing。
- `URL(string:)` 之外，抠视频 ID 的正则要覆盖 `youtu.be/`、`/shorts/`、`/embed/`、`?v=` 四种；长度必须正好 11 位，多了少了都算认不出。纯播放列表（只有 `list=`）没有 ID，不认。
- 域名路由在 `Models/MediaSource.swift`，匹配规则是「**等于该域名 或 以 `.该域名` 结尾**」——**不能用 `contains`**，否则 `douyin.com.evil.example` 会被当成抖音。

- **账号与凭证**：token 在 `~/.env.apify`。⚠️ **那个文件里是裸 token，没有 `KEY=` 前缀**，所以 `sed 's/=.*//'` 之类的脱敏对它无效、会把 token 原样打出来 —— 别那么干。App 里可在设置面板添加多条 token（每次一条，或空格/换行分隔一次粘多条），存 Keychain，**永远不要写进仓库/源码/日志/提交**。两台手机各自维护自己的 Keychain：在一台填过的 key 不会自动同步到另一台。

### ⚠️ actor 的「断线恢复」会把开头几秒当成功结果（2026-11-04 实测）

- 症状：库里出现 0.4 MB / 10 秒、2.8 MB / 70 秒的「整首歌」，`status: Success`，dataset 的 `duration` 却是正确全长（199 / 257），`fileSize` 是 402422 / 2798373。
- 日志指纹：`Download dropped the connection — reconnecting and retrying` → `Audio stream reached the full media duration before the connection closed (observed=199, expected=199)` → `Audio stream complete (0.1 MB)` → `Uploaded 0.4 MB` → `Audio recovery succeeded`，最后还按整首 `Charged 4 min`。
- 原因在 actor：它拿 DASH 流里的时长元数据判「到结尾」，不校验实际收到的字节数；重连后只保留开头那段，仍报成功并全额计费。
- 实测截断片段与同一视频完整文件互相关偏移都是 **0 秒**——是开头 N 秒，不是结尾。
- 触发条件：同一视频**并发或紧邻跑两次**（App 启动时把 running 任务标失败并自动重试，第二次 run 更容易走 recovery）。第一次 run 往往已产出完整文件，仍留在它自己的 KV store `audio-<videoId>.mp3` 里，可免费取回，不用重跑。
- App 侧已兜底（2026-11-04 提交 `09e8e0d` + `f04c8d3`）：`ResultItem` 解析 dataset 的 `duration`/`fileSize`；
  下载后**两道独立校验**，任一命中就删文件 + 报「只取到 N 秒…重试会重新计费」，禁止入库：
  1. `AudioDuration.seconds(at:)` 量落盘文件真实时长 —— 差 > 5 秒、不足预期 90%、或量不出时长；
  2. `AudioTruncation.isUnderBitrate` 用体积反推平均码流 —— 低于配置码流 50% 即残文件。
- ⚠️ **只量时长会漏判**：MP3 的 Xing/Info 头可能写着整首帧数，把 8 MB 整首砍到 500 KB 后
  `afinfo`/`AVURLAsset` 仍报 199 秒（2026-11-04 实测）。字节数不会骗人，所以第二道校验必须有。
- 判定逻辑在 `Services/AudioDuration.swift`（纯函数，可命令行单测）。

**不花命令行验证**：
`swiftc -O Services/MediaExtracting.swift Models/MediaSource.swift Services/YouTubeExtractor.swift Services/DouyinExtractor.swift Services/JSONEscapes.swift Services/AudioDuration.swift Services/ConversionHistoryStore.swift Services/KeychainStore.swift Services/MediaDownloader.swift Models/Job.swift main.swift -o yttest`（后几个只为满足 `YouTubeExtractor` 的 `KeychainStore`/`MediaDownloader` 引用；`AudioDuration` + `ConversionHistoryStore` 覆盖时长/码流截断判定与「付费不自动重试」，共 27 项）（`DouyinExtractor.swift` 是纯 Foundation，可以拉进来提供 `DouyinConfig`，省得写桩；`YouTubeExtractor` 里解析用的 `ResultItem(json:)` 是 `internal`，命令行直接喂真实 JSON）。62 项：来源路由、扩展名/计费、视频 ID 正则、抠链接、**去重键**（同一个视频五种写法算一条、抖音短链路径大小写不能抹平）、Apify 响应解析（成功 / 失败 / 空 / 垃圾地址）、run 状态终态、补 token 重试、进度换算、mp3 魔数校验。
**多 key 轮转纯函数验证**：单独编译 `Services/ApifyKeyStore.swift` + 桩（`KeychainStore` 读写内存、`MusicDebug.log` 空实现）+ 临时 `main.swift`，覆盖：旧 token 拆分迁移、重复 token 去重/恢复、耗尽/失效后选下一个、`attempted` 排除、全部不可用返回 nil、删除当前后落到下一个、401/402/403/429 分类、余额关键词优先于 `limit`、普通 run 失败不轮转、HTML 错误页不展示、掩码不泄露 token 中间段。不要联网、不要读 `~/.env.apify`。
**花钱的端到端验证**：`D2M_YT_URL=<链接>` 环境变量起 App（`ConversionService.submitDemoLinkIfRequested()`）走真实 Apify 链路，**跑之前先问用户**（一次约 ¥0.5）。

## 发布：`tools/d2m.sh`（优先用它，别手抄命令）

仓库里有现成的发布工具，**构建 / 安装 / 启动 / 截图 / 看日志**都在里面。
手抄那些命令的代价很实在：少传一个 `D2M_APP_ID` / `DEVELOPMENT_TEAM`
就会得到一个签名不对、装不上的包，而报错现场离真正的原因很远。

⚠️ **先提交，再安装**：任何代码改动完成后，先把 App 仓库的源码提交到 Git，
再执行 `tools/d2m.sh deploy` / `install`。不要拿未提交的工作区直接装真机；
装之前仍要确认没有正在下载的任务。

**重装前先跑签名预检**（不要先重试 `xcodebuild`）：

```bash
~/.agents/skills/ios-signing-preflight/scripts/ios-signing-preflight.sh \
  --bundle-id <BUNDLE_ID> --team <TEAM_ID> \
  --app ~/MusicApp/build/Build/Products/Debug-iphoneos/Music.app
```

- `VERDICT=login_required`：明确提醒用户打开 Xcode → Settings → Accounts 登录，登录后重跑预检；不要继续 `d2m.sh deploy`。
- `VERDICT=profile_expired/renew_required`：先移走旧描述文件再构建，不能安装旧包。
- `VERDICT=ready`：再确认没有下载任务，之后才安装。

```bash
tools/d2m.sh deploy --yes     # 编译 + 安装 + 启动（最常用）
tools/d2m.sh build            # 只编译
tools/d2m.sh install          # 只安装（会先问一句有没有下载在跑）
tools/d2m.sh devices          # 两台机器各自能看到哪些设备 + 本次会走哪条路
tools/d2m.sh logs D2M_PREVIEW_DEMO=1   # 启动并挂控制台看日志
tools/d2m.sh shot /tmp/x.png  # 截真机屏幕
```

**个人值不进仓库**：团队 ID / bundle id / 设备 ID 从 `~/.config/d2m/env` 读，
脚本里只有占位默认值（`D2M_TEAM` / `D2M_APP_ID` / `D2M_DEVICE` /
`D2M_REMOTE` / `D2M_REMOTE_DEVICE` / `D2M_REMOTE_DIR`）。换台机器就把那个文件建一遍。
个人值都放在 `~/.config/d2m/env`，例如：`D2M_TEAM=<TEAM_ID>`、`D2M_APP_ID=<BUNDLE_ID>`、
本机 UDID `<UDID>`、远端 `<REMOTE_USER>@<REMOTE_HOST>`、远端看到的 CoreDevice UUID `<REMOTE_DEVICE>`。
（注意：2026-12-08 起灵动岛重新使用自建 Live Activity，扩展 bundle id 为
`<BUNDLE_ID>.LiveActivity`；播放三场景 + 暂停收岛契约见下文「灵动岛 / 锁屏」。）

**退出码 3 = 设备不可用**（手机锁着/没连上）。跟「代码有问题」分开，
是为了别对着一条 4016 去查代码。看到 3 就请用户解锁点亮手机，**别反复重试**。

### ⚠️ 手机经常不连在本机上 —— 要会用「远端当 USB 线」

实测本机 `devicectl` 常常看不到手机（`unavailable`，甚至
`Last Connection Date` 停在好几天前），而**另一台常开机的 Mac（下称「mini」）看得到**。
反过来，那台 mini 的钥匙串里**没有本项目的签名证书**（是别人的打包机）。
两边各缺一半，所以做法是：

> **本机编译（签名在本机做完）→ rsync 传过去 → 远端只执行 `devicectl` 安装。**

这不是我们发明的：`~/.agents/skills/tv-video-skill/scripts/deploy-remote.sh` 用的同一套路。
`d2m.sh` 已经把这套内置了 —— `pick_route` 自动判断走哪条路（本机看不到就落远端），
也可以用 `--local` / `--remote` 强制。所以**正常情况下你什么都不用管**，
只有排查时才需要知道底下发生了这件事。

- ⚠️ **两边看到的设备标识不是同一个字符串**：本机是 **UDID**（8 位 + 16 位、一个连字符），
  远端是 **CoreDevice UUID**（8-4-4-4-12、四个连字符）。
  **别混用** —— 拿本机的 UDID 去远端装会报 `error 1000 / device not found`。
  `tools/d2m.sh devices` 会把两边的都打出来；真实值放在 `~/.config/d2m/env`。
- ⚠️ **`D2M_REMOTE_DIR` 必须是远端绝对路径**。写 `~/d2m-build` 的话 `source` 时
  **本地**就把 `~` 展开成了本机家目录，rsync 会去往 `/Users/<本机用户>/...` 写、
  报 `mkpath: Permission denied`。
- ⚠️ **安装必须硬判结果**。别处挂过 `|| true`（见参考脚本里的注释），设备掉线时
  报错被吞掉、脚本照样打「✓ 完成」，看上去装成功了 —— 实际手机上还是旧版本。
  `d2m.sh` 里判的是输出必须含 `App installed`。
- ⚠️ **设备会在两台机器之间「闪现」**：本机刚看到 `available`，下一条命令就
  `error 4000 / peer is no longer reachable`。所以 `d2m.sh` 在非 4016 的失败上会
  **先换另一条路再判死** —— 直接判失败会让用户白等一轮编译。
- 📌 参考脚本里那条「自检完必须干净重启一次」也适用：`devicectl ... --console`
  被 Ctrl-C 断掉的是 **ssh 这头**，手机上那个 App 还带着自检参数在跑。
  `runPreviewDemo` 这类演示跑完记得 `tools/d2m.sh launch` 重启一次，
  否则用户拿到手机时点哪儿都被自检逻辑劫持。

### 用 shell 脚本做这件事时踩过的坑（Mac 自带 bash 3.2）

- ⚠️ **变量后面紧跟中文/全角字符必须加花括号**：`$SCHEME（team=…）` 里的
  `（` 是多字节字符，会被 bash 算进变量名，报 `SCHEME（: unbound variable`。
  写 `${SCHEME}（…）`。**批量加花括号时别把 `"$@"` 改成 `"${@}"`** ——
  bash 3.2 配 `set -u` 时，无参数下 `"${@}"` 会报 `@: unbound variable`，
  而 `"$@"` 正常。
- ⚠️ **bash 3.2 + `set -u` 下空数组不能直接展开**：`env "${arr[@]}" cmd` 在
  `arr` 为空时报 `@: unbound variable`（用 `env` 是这么写、直接 `cmd "${arr[@]}"` 也一样）。
  老写法 `${arr[@]+"${arr[@]}"}`，或判 `${#arr[@]} -gt 0` 再展开。
- ⚠️ **`grep available` 会匹配上 `unavailable`**（子串）。判断设备可用性必须
  **先 `grep -v unavailable` 再 `grep available`**，否则锁着的设备会被判成可用、
  然后每条命令吃一条 4016。
- ⚠️ **`exit` 写在 `$(...)` 里退出不了脚本**：那是子 shell。`require_device`
  这类"拿不到就退出"的函数必须把结果写进**全局变量**、不要用返回值 —
  否则上层拿到空字符串接着往下走，最后死在一条莫名其妙的
  `error 1000 (Name: )` 空设备名报错上，完全看不出真正原因是手机锁着。

### 手抄版本（`d2m.sh` 不好使时的兜底）

签名值走命令行的完整形状：

```bash
xcodebuild -project ios/Music/Music.xcodeproj -scheme Music \
  -destination 'generic/platform=iOS' -configuration Debug \
  -allowProvisioningUpdates -derivedDataPath build \
  DEVELOPMENT_TEAM=<TEAM_ID> PRODUCT_BUNDLE_IDENTIFIER=<BUNDLE_ID> build

xcrun devicectl device install app --device <UDID> build/Build/Products/Debug-iphoneos/Music.app
xcrun devicectl device process launch --device <UDID> --terminate-existing <BUNDLE_ID>
```

只做编译校验、不装真机：加 `CODE_SIGNING_ALLOWED=NO`，不需要任何团队。

传到 mini 上装（手机不在本机时，`d2m.sh` 内部就是这个流程）：

```bash
# 1) 本机构建（同上），然后打包 —— 必须用 ditto，scp -r 会弄坏 .app 里的符号链接
ditto -c -k --keepParent build/Build/Products/Debug-iphoneos/Music.app /tmp/Music.app.zip
scp /tmp/Music.app.zip <REMOTE_USER>@<REMOTE_HOST>:/tmp/

# 2) 在那边解包 + 安装 + 启动（UDID 用那边的 `xcrun devicectl list devices` 查，和本机看到的格式不同）
ssh <REMOTE_USER>@<REMOTE_HOST> 'UDID=<REMOTE_DEVICE>; \
  rm -rf /tmp/D2M && mkdir -p /tmp/D2M && ditto -x -k /tmp/Music.app.zip /tmp/D2M && \
  xcrun devicectl device install app --device $UDID /tmp/D2M/Music.app'
```

- 那台机器**没有** `~/MusicApp`，也不必克隆仓库——只当它是「插着手机的执行端」。
- ⚠️ 那台 macOS 上**没有 `timeout`**（不是 coreutils 环境）。要看 `--console` 又要限时，就后台跑 + `sleep` + `kill`：
  `xcrun devicectl ... --console ... > /tmp/x.log 2>&1 & echo $! > /tmp/x.pid; sleep 24; kill -9 $(cat /tmp/x.pid)`
- ⚠️ 忘了传 `PRODUCT_BUNDLE_IDENTIFIER` 时，装上去会变成 bundle id 为 `com.example.music` 的**另一个 App**：旧的 Music 及其沙盒里的下载内容会变成孤儿（旧 App 还在、新 App 资料库是空的）。
- ⚠️ **不要**为了装真机把 team / bundle id 写回 `project.pbxproj`，那会把个人配置带进公开仓库。命令行传值优先级最高，足以完成签名。

## 通用：从零命令行构建并安装到真机（新工程参考）

不打开 Xcode GUI 也能建工程、签名、装真机：

1. **手写工程文件**：`objectVersion = 77` + `PBXFileSystemSynchronizedRootGroup`，目录内 `.swift` 自动进编译，不必逐个列文件；配 `GENERATE_INFOPLIST_FILE = YES`。
2. **Info.plist 必须放在同步目录之外**，否则和自动生成清单冲突，报 `Multiple commands produce .../Info.plist`。
3. **纯逻辑先用命令行验证**：`swiftc` 把那个 `.swift` 加一个 `main.swift` 编成 macOS 命令行，直接喂真实链接，不用模拟器/真机（本机没有 iOS 模拟器运行时也能验）。
4. **拿团队 ID**：`security find-certificate -c "Apple Development: <email>" -p | openssl x509 -noout -subject`，取 `OU=`。
5. **构建/安装**：**直接用 `tools/d2m.sh`**（见上一节），别在别处再抄一份命令 ——
   本项目的调用形状是 `-project ios/Music/Music.xcodeproj -scheme Music
   -destination 'generic/platform=iOS' -configuration Debug -allowProvisioningUpdates
   -derivedDataPath build`，外加 `DEVELOPMENT_TEAM=` 和 `D2M_APP_ID=` 两个个人值。
   - ⚠️ 本机看不到手机时 PUA 也用不了（PUA 跑在本机、设备挂在 mini），转视频这类子页面无法自动点进去截图，只能装完后让用户自己确认一次。
   - ⚠️ 不要用 `cp` 批量「恢复工作区里含未提交改动的文件」：路径写错会生成同名的第二份 `.swift`，构建报 `Multiple commands produce '…/X.stringsdata'`。要把「只提交自己的 hunk」和「保留别人 WIP」同时做到，先备份 → `git checkout --` 拿基线 → 重新应用自己的改动 → `git add` → 再把备份覆盖回工作区。
   - ⚠️ **装之前必须先确认 App 里没有正在下载的任务，有就等它下完再装。严格遵循。** 安装会终止正在运行的 App，而下载是进程内的 `URLSessionDownloadTask`：一装就断。新版会在下次启动把这些记录标成「已中断」：抖音自动重试重下，YouTube 只标失败等用户确认（不会自动再开一次 run）。但**已经花出去的那次 run 不会退回**。确认方式：直接问用户（屏幕上就有「进行中 N · 等待 N」），不要靠猜、不要图快先装再说；同理，`process launch --terminate-existing` 也不要对着有下载在跑的 App 用。
7. **启动**：`xcrun devicectl device process launch --device <UDID> <bundleID>`
8. **首次必须由用户在手机上信任证书**：设置 → 通用 → VPN与设备管理 → 开发者App → 信任。否则报 “invalid code signature / profile has not been explicitly trusted”。这一步只能用户点，别尝试代劳。
9. **免费个人团队 7 天过期**：到期 App 打不开，重跑 `tools/d2m.sh deploy` 即可。
   重跑前先用 `~/.agents/skills/ios-signing-preflight/scripts/ios-signing-preflight.sh` 判断是账号问题还是 profile 过期；前者先提醒用户登录，不要先构建。
10. **图标**：单尺寸 1024×1024 PNG + 资产目录 `AppIcon.appiconset`（`"platform":"ios"`、`size 1024x1024`）+ 构建设置 `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`；无设计稿时用 `rsvg-convert -w 1024 -h 1024 icon.svg -o icon-1024.png` 确定性出图。

### 老设备：iPhone 8 Plus / iOS 16（libimobiledevice 路线，2026-11-10 实测）

8 Plus 这类老设备经常在 `devicectl` 里看不到（Xcode 26 的 devicectl 对 iOS 16 设备不稳），
但插着它的 Mac mini 能用 libimobiledevice 直连。**签名仍然在本机做，mini 只当 USB 线和安装器。**

实测环境：

| 项 | 值 |
|---|---|
| 设备 | iPhone 8 Plus，`iPhone10,2`，iOS 16.7.16（该机型最高 16.7.x） |
| UDID | `<UDID>` |
| 宿主机 | Mac mini `<REMOTE_USER>@<REMOTE_HOST>`，Xcode 26.0.1 |
| 工具 | Homebrew `libimobiledevice 1.4.0_2` + `ideviceinstaller 1.2.0_1`；无 sudo |
| 工具路径 | `/opt/homebrew/bin/{idevice_id,ideviceinfo,ideviceinstaller,idevicedebug,idevicescreenshot}` |

⚠️ **非交互 ssh 的 PATH 没有 `/opt/homebrew/bin`**。直接 `ssh ... ideviceinstaller` 会 `command not found`；
写绝对路径，或命令前 `export PATH=/opt/homebrew/bin:$PATH`。

流程：

1. **确认设备和系统版本**（手机解锁、点「信任」）：

   ```bash
   ssh <REMOTE_USER>@<REMOTE_HOST> '/opt/homebrew/bin/idevice_id -l'
   ssh <REMOTE_USER>@<REMOTE_HOST> '/opt/homebrew/bin/ideviceinfo -u <UDID> -k ProductType; \
     /opt/homebrew/bin/ideviceinfo -u <UDID> -k ProductVersion'
   ```

   多台设备同时插着时必须带 `-u <UDID>`，不要依赖默认设备。

2. **本机签名构建**，部署目标必须 ≤ 设备系统（如 `IPHONEOS_DEPLOYMENT_TARGET = 16.2`）：

   ```bash
   xcodebuild -project <...>.xcodeproj -scheme <Scheme> -configuration Debug \
     -destination 'generic/platform=iOS' -allowProvisioningUpdates \
     -derivedDataPath /tmp/dd-ios16 CONFIGURATION_BUILD_DIR=/tmp/dd-ios16 \
     DEVELOPMENT_TEAM=<TEAM_ID> build
   plutil -p /tmp/dd-ios16/<App>.app/Info.plist | grep MinimumOSVersion
   ```

   产物必须是 `arm64`；`MinimumOSVersion` 要等于或低于 16.7.16。

3. **打包传输**（不要 `scp -r`，会破坏符号链接）：

   ```bash
   ditto -c -k --keepParent /tmp/dd-ios16/<App>.app /tmp/<App>.zip
   scp /tmp/<App>.zip <REMOTE_USER>@<REMOTE_HOST>:/tmp/
   ssh <REMOTE_USER>@<REMOTE_HOST> 'ditto -x -k /tmp/<App>.zip /tmp/ios16-install/'
   ```

4. **安装**。`ideviceinstaller 1.2.0` 的命令是 `install PATH`，**不是 `-i`**：

   ```bash
   ssh <REMOTE_USER>@<REMOTE_HOST> '/opt/homebrew/bin/ideviceinstaller -u <UDID> install /tmp/ios16-install/<App>.app'
   ```

   必须看到 `Install: Complete` 才算成功；脚本里硬判这一行，不要 `|| true`。
   已安装过、要保留 App 数据和设置时用 `upgrade PATH`；`install PATH` 用于全新安装。
   2026-12-03 8 Plus 实测 `upgrade` 后原设置和历史仍在。

5. **启动**。要带 `--detach`：

   ```bash
   ssh <REMOTE_USER>@<REMOTE_HOST> '/opt/homebrew/bin/idevicedebug -u <UDID> --detach run <BUNDLE_ID>'
   ```

   ⚠️ **不加 `--detach` 会挂调试器**：App 一切后台/锁屏/连接一断，进程立刻被
   `Exit due to signal: 9` 杀掉，回到 App 看到的是重启后的空闲界面，表现为「点了开始没反应」。
   也可以装完后让用户直接点桌面图标，效果一样。

6. **验证**：

   ```bash
   ssh <REMOTE_USER>@<REMOTE_HOST> '/opt/homebrew/bin/ideviceinstaller -u <UDID> list --user | grep <BUNDLE_ID>'
   ssh <REMOTE_USER>@<REMOTE_HOST> '/opt/homebrew/bin/idevicescreenshot -u <UDID> /tmp/shot.png'
   ```

   `idevicescreenshot` 需要设备侧 developer disk image 可用；iOS 27 新设备常报
   `Could not start screenshotr service: Invalid service`，这时不要死磕，改用 PUA 或让用户确认。

**常见错误**：

| 现象 | 原因 / 处理 |
|---|---|
| `command not found: ideviceinstaller` | 非交互 ssh 的 PATH 不含 `/opt/homebrew/bin`，用绝对路径 |
| `invalid option -- i` | 1.2.0 用 `install PATH` 子命令，不是 `-i` |
| `Could not connect to lockdownd` / 设备列表为空 | 手机锁屏、没点「信任」、USB 松动；解锁后重试 |
| `ApplicationVerificationFailed` / profile 不包含设备 | 描述文件没把 UDID 加进去或已过期；先跑签名预检再构建 |
| 安装成功但点开闪退 | 部署目标高于系统，或用了 iOS 17+ API 没做可用性分支 |
| 点「开始」没反应，日志有 `Exit due to signal: 9` | `idevicedebug` 没加 `--detach`，见上 |

## App 结构（对齐 Apple 音乐 App）

- **全屏播放页（2026-12-11 起对齐汽水音乐滑动切歌）**：`Views/PlayerView.swift` 是深色沉浸页，结构固定为「顶部菜单/返回 + 自适应高度圆角封面卡（卡内当前歌词、视频切换；整张卡可点开歌词）+ 作词/作曲 + 歌名 + 歌手 + 歌词/音效/分享动作 + 进度/播放模式 + 底部三栏（资料库 / 播放 / 设置）」。**上一首/下一首按钮已删除**，底栏只有 3 项；全量歌词和音效选择分别走 sheet。底部右栏是设置而不是歌词（2026-12-11 用户明确要求），设置 sheet 必须由 `PlayerView` 自己弹出——播放页是 `fullScreenCover`，根视图上的设置 sheet 会被盖住。只改渲染层，`MediaPlayer` / `LyricsStore` / 灵动岛状态机不动。
- **点播放窗口直接进歌词，不展示「查看歌词」**（2026-12-11 用户明确要求）：封面卡本身就是歌词入口，卡内不要再放「查看歌词 ›」文案，播放菜单里也不要加「查看歌词」按钮；动作栏/底栏的「歌词」图标只作为辅助入口保留。署名区没有作词/作曲时直接留空，**不要显示「来自资料库 · 时长」**。
- **播放页顶栏只留左侧菜单和右侧音效/头像**（2026-12-11 用户明确要求）：不要「↕ 滑动切歌」提示、不要「熟悉模式」、不要「正在播放/播放中」标题、右上角不要搜索图标。滑动能力靠操作本身传达，不靠常驻文案。
- **歌名后面不要挂「本地」「音效」标签**（2026-12-11 用户明确要求）；只有视频条目可以保留「视频」标签。无歌词时封面卡中间留空，不要用「正在播放」当占位文案。
- **播放页底部状态行不要写「正在播放 · 本地文件 / 本地播放 · 离线可用」**（2026-12-11 用户明确要求）。这行只保留播放模式按钮；只有在用户选了音效时才显示「音效：名称」，原声状态不再补一句本地播放说明。
- **播放页是固定单屏，不能再用 `ScrollView`**：上下滑动是切歌手势，滚动容器会和手势抢事件。封面卡高度按可用高度算 `min(380, max(244, availableHeight - 286))`，下方 credits/song/actions/progress 保持原间距；改完必须在模拟器截图确认「封面卡、歌名、动作、进度、三栏底栏」同屏可见。
- **滑动切歌规则**：手势只挂在封面到进度条的内容区（不含顶栏和底栏）；纵向位移必须大于横向，滑动距离 `> 60` 或预测终点 `> 180` 才触发。上滑走 `player.nextLooping()`，下滑走 `player.previousLooping()`——**滑动是明确的“上一首”，不能走 `previous()` 的 3 秒回开头规则；首尾无限循环，队尾上滑回第一首、队首下滑回最后一首**。拖拽中内容按 `translation.height * 0.18` 跟手，松手 spring 回位。**成功切歌和到边界都不弹任何 toast/提示**（2026-12-11 用户明确要求）。
- **封面图不要用固定 `ArtworkView(size: 720)` 或裸 `Image.scaledToFill()` 直接塞进 ZStack/ScrollView**：2026-12-10 实测会按图片原始尺寸把整页撑到 1024pt，表现为顶部栏/歌名跑到屏幕外、卡片看起来横向偏移。正确写法是 `Color.clear.overlay { Image(...).resizable().scaledToFill() }.clipped()`，背景层和卡片层都要这样包，宽度才会由屏幕/卡片决定。
- **播放页首屏高度预算**：封面卡约 380pt；credits / song / actions / progress 的 top padding 约 14 / 12 / 16 / 6。再高会把进度条时间或模式行压到 `safeAreaInset` 底栏下面；改完必须在模拟器截图确认「封面卡、歌名、动作、进度、底栏」同屏可见。
- **资料库主页（2026-12-10 起参考汽水音乐）**：顶部只保留左侧菜单和右侧当前封面，不再显示「资料库」标题和齿轮；首屏是深色「继续播放」大卡（封面、标题、进度、播放/下一首），下面是圆角歌曲卡片列表；底部固定三栏（播放列表 / 播放 / 设置），中间播放键是 58pt 描边圆。排序只放在顶部菜单，不再占底栏；转视频也不再占底栏。不再使用滚动玩偶和迷你播放条（`Views/ScrollBeastView.swift`、`Views/PlayerBar.swift` 已删）。列表仍保留左滑删除/跳过前奏，`LibraryHeroCard` / `LibraryBottomBar` 在 `Views/LibraryChrome.swift`。
- **播放列表行的交互是「只播放、不跳详情」**：点歌曲行只调用 `service.play(item)`，不要再写 `player.isExpanded = true`；详情页继续由顶部当前封面或正在播放卡进入。`ConversionService.play(_:)` 本身只负责起播，是否展开由列表入口决定。
- **转视频只在设置里**：资料库右上角齿轮或底部「设置」打开 `SettingsView`（sheet），设置第一项「转视频」通过 `NavigationLink` / `navigationDestination` 推到 `ConvertView`；资料库菜单和空状态不再直接开转视频，空状态只提供「去设置」。`ConvertView` 不能再自带 `NavigationStack`。设置 sheet 必须同时注入 `service` 和 `player`，否则转视频里的 `JobRow` 缺 `MediaPlayer` 环境对象。命令行截图验证用 `tools/d2m.sh launch D2M_START_SCREEN=settings` 或 `D2M_START_SCREEN=convert`，正常启动仍直接进资料库。
- **截图里出现半透明大圆/悬浮球时，先判定是不是系统浮层**：同样的圆如果出现在系统「设置」页，就是辅助触控/系统悬浮层，不是 App 的 `symbolEffect` 或布局问题；切到设置截一张对照图再改代码，避免把系统 UI 当回归修。
- **转换记录页只展示「结论 + 一句话原因 + 动作」**：完成项两行（标题；状态 + 来源/大小），右侧播放键；失败项右侧重试键，付费来源**手动**重试前先弹一次费用确认。不要再把「已保存到手机」同时写在状态行和绿色标签里，那是同一事实说两遍。
- **「清除」入口必须常驻顶部工具栏**，不能藏在列表末尾的 section footer：任务一多，footer 永远在屏幕外，用户会以为功能消失了。菜单拆成「清除已完成（N）」和「清除失败（N）」，因为 `clearFinished()` 一次清掉两类记录会让「清除已完成」名不副实。
- **两个列表的职责已分开（2026-11-04，提交 `0aadd05`）**：`下过又删了`（`Documents/library-history.json`）只承载「这条链接下过、后来删了」；`转换记录`（`Documents/conversion-history.json`）只表示「跑过什么、现在什么状态」。从资料库删歌时，转换记录里同源的「已保存」条会一起消失（`ConversionService.delete` → `dropHistory`），不再两处各留一条。
- `下过又删了` 支持整段「清空（N）」和左滑删单条，都走 `ConversionService`，会按去重键把转换记录里同源、且**不在跑**的任务一并清掉；清空前必须确认，因为清空 = 忘掉「这条下过」，之后贴同一条会直接下载（YouTube 重新计费）。判定逻辑 `ConversionHistoryStore.jobIDsToDropRelating(to:in:keyFor:)` 是纯函数，命令行可测。
- **转换记录持久化在 `Documents/conversion-history.json`**（`Services/ConversionHistoryStore.swift`，最多 200 条）：失败记录在重启/发布后仍然保留，可直接点重试；「清除已完成」「清除失败」会同步改写这份文件。上次没跑完的 `queued/running` 任务在启动时先转成失败，再对**没自动重试过**的记录重新入队一次（`Job.autoRetried` 标记防止每次启动反复重跑）。**付费来源不自动重试**：启动时只把 `queued/running` 的 YouTube 任务转成失败并提示「重试会重新计费」，必须用户手动点（手动重试走费用确认）。免费来源仍自动重试一次。文件解码失败会留档成 `conversion-history.json.corrupt-<时间戳>` 后从空历史开始，不阻塞启动。
- 失败原因要在状态层翻成中文再给视图：URLSession 的 `The request timed out.` 这类英文原文不上页面，`URLError` 的常见 code 在 `ConversionService.userFacingMessage(for:)` 里统一映射。
- 播放：资料库首屏是**继续播放卡**（封面、标题、进度、播放/下一首），点开是**汽水式全屏播放页**（`PlayerView`）：沉浸封面卡 + 当前歌词、歌名/标签/歌手、歌词/音效/分享、进度/模式、底部三栏（资料库 / 播放 / 设置）；视频切换在卡片内。旧的迷你播放条和滚动玩偶已在 2026-12-10 删除。
- 封面：下载完用 `AVAssetImageGenerator` 抽视频第 1 秒的帧存 `<id>.jpg`，同时作为锁屏 `MPMediaItemArtwork`。抽帧失败用渐变音符占位图，不阻塞入库。
- 队列：以资料库顺序为队列，一首播完自动下一首。锁屏/系统遥控等「按上一首」仍遵循音乐 App 习惯——播放超过 3 秒先回到开头，3 秒内才切上一首；播放页下滑手势是例外，永远切到上一首并循环（`previousLooping()`）。
- 分层：播放器不碰文件系统，由 `ConversionService` 注入 `configure(files:artwork:)`；视图只读状态、只发指令。
- 后台播放：`scenePhase` 变 background 时把 `showsVideo` 置 false，`VideoSurface` 被移除即自动摘掉 `AVPlayerLayer`，音频不中断；回前台恢复画面。
- ⚠️ **播放状态必须让视图单独观察**：`PlayerView` / `LibraryView` / `LibraryHeroCard` 只持有 `ConversionService` 这个 `EnvironmentObject` 时，读 `service.player.isPlaying` 不会随播放器刷新 —— 图标会停在旧状态（点了暂停、按钮还显示暂停图标），全屏进度条也不动。App 入口要额外 `.environmentObject(service.player)`，这些视图各自声明 `@EnvironmentObject private var player: MediaPlayer`。
- ⚠️ **进度条不能直接 `Binding(get: player.progress, set: player.seek)`**：`AVPlayer.seek` 是异步的、`elapsed` 又由 0.5s 周期观察者回写，`get` 与 `set` 不同步 → 拖的时候进度条被观察者拉回旧位置，手感就是「拖不动/没法快进」。正确做法：按住（`onEditingChanged(true)`）期间**停止观察者回写 `elapsed`**、`set` 只改 UI，松手（`false`）再落一次 seek；`seek` 里顺手乐观更新 `elapsed` 并 `updateNowPlaying()`。落点 `MediaPlayer.beginScrubbing/scrub(to:)/endScrubbing`。
- ⚠️ **锁屏/控制中心要能快进，必须自己注册遥控命令**：只注册 play/pause/next/previous 的话，锁屏上**没有可拖的进度条** —— 表现为「锁屏上完全没法快进」（听 1~2 小时的长音频时这是唯一的快进手段）。要注册 `changePlaybackPositionCommand`（任意位置拖动，和 App 内进度条同一套 `seek`）。
- ⚠️ **`skipForward/BackwardCommand`（±15 秒）和 ⏮/⏭ 是互斥的，别两个都开**：锁屏那块「正在播放」小组件**只有三个按钮位**，系统在「启用了 skip」时会用 ±15 顶掉切歌按钮，两组不会同时出现 —— 一旦启用，**锁屏上就再也切不了歌**，只能解锁进 App。2026-10-19 实测决策：**关掉 ±15、保住切歌**（切歌在锁屏上更高频，「跳一段」有进度条兜着、还能落任意位置）。关法是在 `registerRemoteCommands()` 里 `skipForwardCommand.isEnabled = false` / `skipBackwardCommand.isEnabled = false`（不 `addTarget` 不够，系统会自己禁用，但显式关掉意图明确）。注意 AirPods 双击/三击跟着走同一对命令，关掉后变成切歌。若哪天改回 ±15：`preferredIntervals` 类型是 `[NSNumber]`，`Double` 字面量**不能**隐式桥接，写 `[NSNumber(value: 15.0)]`。
- ⚠️ **`isPlaying` 不能只手翻**：由 `player.observe(\.timeControlStatus)` 驱动（`.playing` → true、`.paused` → false、`.waitingToPlayAtSpecifiedRate` 保持现状），`toggle()` 也以 `player.timeControlStatus` 判断该 pause 还是 play。否则播完、被系统中断、缓冲时图标都和实际不符。

## 音效（九套预设，数据驱动）：走 MTAudioProcessingTap，不换播放内核

目标是对齐商业 App 的「音效九宫格」。**不要改用 AVAudioEngine**：本 App 要放 mp4，画面挂在
`AVPlayerLayer` 上，把音频搬到 AVAudioEngine 就得自己维护音画同步（GitHub 上 equal-sounds 那种做法
整条 `Player` 都要重写）。tap 挂在 `AVPlayerItem.audioMix` 上，seek／画面／锁屏／后台全都照旧。

**架构：预设是数据，不是代码。** 九套全在 `Resources/effectPresets.json`，引擎 `EffectProcessor`
按配置组装模块链；加一套音效只改 JSON、不碰 Swift、不发版。QQ音乐（本地 50+ 个 `.aep`）和
汽水音乐（服务端下发）都是这个结构，反编译证据见 skill `android-apk-intel`。

- 处理顺序（固定）：`去次声 → EQ 段 → 谐波激励 → 饱和 → 中侧展宽 → 环境声/卷积 → 底噪 → 输出增益
  → 低频段限幅 → 响度护栏 → 柔性软削波`。
- 模块 `type`：`rumbleCut / eq / harmonics / saturation / width / ambience / convolver / noise / adaptiveTilt / gain`。
- 落点：`Services/AudioEffects.swift`；接入点 `MediaPlayer.startCurrent` 里 `replaceCurrentItem` 之后
  `installAudioEffect(on:asset:)`。设置页是一个 Picker（关闭 + 九套），UserDefaults 键 `audioEffect.presetID`。
- 限幅与响度护栏**不写进 JSON**：它们是全预设共用的保护，跟音色无关。

### 当前实测（《夜曲》25 秒，`build/fx-demo/swiftcheck` 跑的是线上那份 JSON）

| 预设 | 低频 20-120 | 低中 120-300 | 人声 300-3k | 高频 3-8k | LR 相关 | 削波 |
|---|---|---|---|---|---|---|
| 超重低音 | +1.6 | +2.8 | ±0 | −0.7 | 0.75 | 0% |
| 清澈人声 | −3.3 | −2.5 | −1.7 | +1.5 | 0.66 | 0% |
| 摇滚 | −0.7 | +3.1 | +3.9 | +5.7 | 0.53 | 0% |
| 复古唱片 | −5.0 | +3.1 | +3.8 | +2.4 | 0.77 | 0% |
| HIFI现场（卷积） | −3.6 | +2.1 | +0.7 | +0.6 | **0.37** | 0% |
| 动感电音 | −2.1 | −1.5 | −1.7 | −1.5 | 0.32 | 0% |
| 3D音效 | −2.5 | +1.0 | +1.1 | +1.0 | 0.36 | 0% |
| 360环绕 | −3.9 | −0.7 | −1.0 | −1.0 | 0.37 | 0% |
| 智能音效 | −0.7 | +1.9 | +0.6 | +1.4 | 0.64 | 0% |

原曲基线：低频 21%、人声 28%、LR 0.68。**改任何参数都要重跑这张表**，写在下面「验证」一节。

### 验证（改完必做，别靠耳朵判断数值）

```bash
# 1) 离线跑 DSP（读的正是 App bundle 里那份 JSON）
swiftc -O -o build/fx-demo/swiftcheck/check \
  build/fx-demo/swiftcheck/main.swift ios/Music/Music/Services/AudioEffects.swift
build/fx-demo/swiftcheck/check 源.wav 输出.wav <presetID>
# 2) 量指标：频段增减 / 频谱重心 / 声道相关 / 削波比例
python3 build/fx-demo/measure.py 源.wav 输出.wav
# 3) 真机：D2M_AUDIO_FX=<presetID> 启动即带该音效（不写盘）
xcrun devicectl device process launch --console --terminate-existing \
  -e '{"D2M_DEBUG":"1","D2M_AUDIO_FX":"hall"}' --device <UDID> <bundleID>
```

真机日志要看的四行：`预设库已加载，9 套`（JSON 进了 bundle）、`<预设>已挂上《歌名》`（mix 挂上）、
`准备就绪 —— …, 44100Hz/2ch float/平面`（格式）、`音效[预设]：已处理 5s，峰值 0.95，低频限幅 0.xx，响度补偿 ±x.x dB`。
**真机实际格式是 44100Hz/2ch/float/平面**（mp3 与 mp4 都是），交织/int16 两条分支至今没在真机跑到过，
属防御性代码。`低频限幅` 长期低于 0.5 = 压得太狠；`响度补偿` 应当是 0.0（死区内直通）。

### 踩过的坑（每条都是实测，不是推测）

**DSP 侧**

- ⚠️ **低频搁架的中心频率决定成败**：45Hz 中心在 100Hz 处只有 +0.8dB —— 流行歌的低频能量集中在
  60-120Hz，正好落在裙边上，增益 12→22dB 都听不出变化。**85Hz 中心**才有效（100Hz 处 +5dB）。
- ⚠️ **先切掉 20Hz 以下**（`rumbleCut 28`）：shelf 会把听不见的次声一起抬起来，白吃余量、逼着限幅器
  压整块，结果低音反而更弱（实测 20-60Hz 占比 33% → 加高通后 51%）。
- ⚠️ **低音要两条腿**：手机外放放不出 60Hz，只提 EQ 只会变糊；`harmonics` 支路（低频 → 过载 → 取谐波）
  让耳朵按缺失基频补出低频感。
- ⚠️ **限幅只能作用在低频段**：全带限幅把人声一起压掉（实测 300-3k −6.6dB、低频只 +0.5dB），
  用户第一反应就是"低音没重、人声倒变小了"。
- ⚠️ **分频不能「低通+高通相加」**：二阶巴特沃斯在分频点相位相反，相加塌一个深坑（120-300Hz −8.5dB）。
  必须「低段=低通(p)，高段=p−低段」。
- ⚠️ **限幅器无前瞻时：收要立刻、放才铺斜坡**。块内从旧增益往下坡会让块首样本继续用大增益（削波到 1.119）；
  释放用 0.5%/块 又太慢（7 秒才恢复 3dB，人声整体掉 5dB），现在 5%/块。
- ⚠️ **响度补偿别做成"强行拉平"**：满电平母带上"总响度不变"和"低音变重"互斥，拉平等于低音加多少就从
  人声扣多少（实测人声 −2.5dB）。QQ音乐 的预设里根本没有这一级。现在是**带死区护栏**：偏离 ≤2dB 直通。
- ⚠️ 补偿增益的**削波余量上限只能用在"提升"方向**，无条件限制会在"不需要补偿"时也压掉 4dB。
- ⚠️ **满电平母带的物理约束**：抖音下来的曲子基本 0dBFS，峰值离天花板只剩 1dB，加低音的每一 dB 只能
  从"整体压低 / 削波 / 少加"三者里选。当前取折中，想要更猛只能上前瞻限幅（见待办）。
- ⚠️ **中侧展宽别贪**：`amount` 到 2.0 相关度掉到 ≈0，折叠成单声道就没了；1.3–1.4 是安全区。
- ⚠️ **底噪的 LCG 必须 UInt32 整数运算**：Float 累乘一帧内就溢出成 inf（输出峰值 1e19）。
- ⚠️ **饱和归一化除以 `tanh(drive)`，不是 `drive`**：后者会把整条链压掉 6-10dB。
- ⚠️ **回调里不能分配内存**：所有工作区在 `prepare` 里按 `maxFrames` 预分配。

**卷积混响（`Convolver`，8192 抽头 ≈170ms IR，频域 overlap-add）** —— 六个坑，按序：

1. **别用 `vDSP_ctoz/ztoc`**：stride 单位是 DSPComplex 不是 Float，配 `withMemoryRebound` 极易错位
   （差几个数量级）。手工打包 `rp[k]=x[2k]; ip[k]=x[2k+1]`，代价可忽略。
2. **bin0 是 DC + Nyquist 打包**（DC 在 realp[0]、Nyquist 在 imagp[0]），按普通复数相乘会混在一起
   → 冲激响应偏上千倍。bin0 单独乘。
3. **两个频谱相乘后归一化是 1/(4n)**（正变换 2×、相乘 4×、逆变换 2n×），不是 1/(2n)。
4. **湿声不能回灌输入**：先存干声再叠加，否则正反馈（能量涨 8000 倍）。
5. **IR 要做能量归一**（sum(h²)=1），否则整体响 6-8dB。
6. **立体声 IR 要分通道用**，两路共用一份会让湿声完全相关、声场反而变窄（0.68→0.73）。

校验方式：喂一个冲激，输出必须与 IR 逐样本相等（现在误差 0.000000）。

**其它**

- ⚠️ **延时线的 `withUnsafeMutableBufferPointer` 闭包里不能再读同一个数组**（`buffers.count`），
  真机直接 `Fatal access conflict` 崩溃。
- ⚠️ **取音轨是 async**（`loadTracks` 取代弃用的 `tracks(withMediaType:)`），加载完必须验
  `player.currentItem === item` 才挂 mix。
- ⚠️ **设备登记**：Xcode 自动签名只在设备连在**本机**时才会把 UDID 写进账号并重签 profile；设备挂在
  Mac mini 上时 `xcodebuild -showdestinations` 根本列不出来，远程装报 `0xe8008012`。正确顺序：
  手机插本机 → `xcodebuild -destination "id=<UDID>" -allowProvisioningUpdates` 构建一次 → 再 `devicectl` 装。
  别只看 `devicectl list devices` 的 `available`，那状态会闪一下就没。

### 待办（本次没做，下次接手看这里）

1. **前瞻限幅**：把输出延迟一个块（~23ms）用下一块峰值提前压增益，能同时做到"低音更猛 + 不削波"，
   代价是视频场景音画不同步约 23ms。落点 `EffectProcessor.applyGuards`。
2. **HRTF 双耳渲染**（360环绕/3D 的下一步，对齐 QQ 的 `BinauralSurroundRenderer`）：需要嵌入公开 HRIR 集
   （MIT KEMAR / SADIE II，注意商用授权）＋ 球谐或直接卷积。现在只是中侧展宽 + 并联延时。
3. **人声处理**（清澈人声的下一步）：汽水有 `CherEffect`、QQ 有 `IntelligentVoiceEffect`，都是独立的人声
   增强模块；我们目前只有 EQ。方向：人声频段检测 + 动态 EQ，而不是固定曲线。
4. **对齐商业 App 的做法（已调研，结论是"不做"）**：拿不到它们的原始参数——QQ 的 `.aep` 参数语义绑在闭源
   引擎上、IR 加密；汽水是服务端下发（APK 里连参数名都没有）。唯一可行是"录它的输出→测指标→反解我们自己的
   参数"（clean-room 对齐）。用户 2026-11-10 决定暂不做。GitHub 上也没有现成工具（搜过 `汽水音乐`、
   `frida audio effect`、`reverse audio effect preset` 均无结果）。
5. **复古唱片的底噪**：现在是白噪低通，不是真实黑胶的随机爆点。

## 跳过开头 / 结尾 + 编辑框里试听

左滑歌曲 → 「跳过开头/结尾」编辑框，两张数字输入框，**只是播放时跳过、不改文件**。
落点：`Services/IntroSkip.swift`（数据）+ `Services/MediaPlayer.swift`（播放侧）

- **只有一个口径来源**：`MediaPlayer.activeEnd`。进度条、剩余时间、自动切歌、
  锁屏那条进度条的时长（`MPNowPlayingInfoPropertyPlaybackDuration`）全都用它。
  任何一处改回 `duration`，界面立刻自相矛盾：进度条到底了歌还在放，
  或者停在 0:00 却说「还剩 12 秒」。
- ⚠️ **锁屏那条进度条要交 `activeEnd` 而不是 `duration`**：交给系统真实时长的话，
  设了跳过结尾的歌在系统的进度条上**永远走不到头**。
- ⚠️ **`savePosition` 判「停在片尾」也要用 `activeEnd`**：设了跳过结尾的曲子会停在
  `duration - 结尾秒数`，那一刻离真实末尾还差好几秒，用 `duration` 判的话
  会把这个位置原样存下来，下次续播一进来就是「已经放完」。
- ⚠️ **「续播点」和「跳过开头」取更靠后的那个**：上次听 5 秒就退出、而前奏起点是
  12 秒 → 该从 12 秒起，不是从 5 秒接着听前奏；反过来续播点已经到 1:30 就别往回拽。
  `restorePosition` 里 `max(saved, skip)` 就是这条。

### 试听（「改完之后马上试听」）

要听的是**还没保存的数字**，而播放器按存档放 —— 这是这个功能真正的难点。

- **试听走主播放器，不另开 AVPlayer**：它本来就有一条完整链路（AVPlayer、锁屏、
  动画封面都在上面），试听要的正是「跟真放一样，只是区间不同」。
  另开一路等于再养一套这些东西，还要处理「两路声音谁说了算」。
- 实现是 `MediaPlayer` 里一个 `previewRange` **盖在存档设置之上**：
  `activeEnd = previewRange?.to ?? effectiveEnd`。
- ⚠️ **试听不能等于保存**。真拿草稿去改 `IntroSkip`，用户按「取消」就回不去了
  （值已经写进 UserDefaults）。"先听再决定"的前提是听的时候什么都不落地。
- ⚠️ **试听到点绝不能当成「这首放完了」** —— 那会切下一首。用户点的是试听，
  结果被扔到别的歌上，比不放还糟。`finishAtTrim()` 里第一件事就是判
  `previewRange != nil` 并只收掉试听。
- ⚠️ **光把保护写在 `finishAtTrim()` 里不够 —— 调用点不能提前判 `hasNext`。**
  这里真错过一次，而且错得很隐蔽：周期观察者原本写的是
  `if self.hasNext { 切下一首 } else { self.finishAtTrim() }`，
  于是 `hasNext` 为真时**根本走不到** `finishAtTrim()`，那条保护形同虚设。
  判断逻辑**只能有一个出口**：观察者无条件调 `finishAtTrim()`，
  由它按「试听 → 有下一首 → 最后一首」的顺序自己分流。
  只要在调用点再分叉一次，后面新增的任何保护都可能被绕过去。
- 📌 **这条是 `D2M_PREVIEW_DEMO=1` 抓出来的，肉眼和单测都抓不到。**
  当时的日志两行就把问题钉死了：
  ```
  试听演示 起播：《安靜》区间=4→7s activeEnd=7s 试听中=true   ← 区间生效了
  试听演示 收尾：还在《茄子蛋 浪子回頭》上=false             ← 但被切走了
  ```
  所以自检要打**明白的是/否**（`✅ 通过` / `❌ 失败：…`），别只打事实让别人自己比对 ——
  这类错在"事实"里看着挺正常，一眼扫过去不会觉得不对。
- **换一首试听不还原回原曲**（停在那首、位置回 0:00），**同一首上试听才还原原位**
  （那次点击没打算换歌）。不用 `addBoundaryTimeObserver`：`activeEnd` 判据 +
  0.5 秒周期观察者已经够，多一个观察者就多一处要清理的东西。
- ⚠️ **试听期间不写续播存档**：用户并没有真的听到这儿，存了的话下次续播会接到
  试听那 3 秒上。
- ⚠️ **别让人为了听 3 秒结尾等 4 分钟**：只设了跳过结尾时，试听区间取
  「末尾往前 15 秒」；只设了开头取「起点往后 15 秒」；两头都没设取开头 15 秒。
  按钮文案把区间写出来（`试听 3:57 → 4:12（0:15）`），一眼能看出填错没有。
- 真机自检：`tools/d2m.sh logs D2M_PREVIEW_DEMO=1`
  （`MediaPlayer.runPreviewDemoIfRequested()`）—— 验「试听区间压过存档设置」
  和「到点不切歌」这两条命令行点不到 UI 就验不了的不变量。

## 音量均衡（跨曲响度归一化，2026-11-13）

**症状**：有的歌明显响、有的歌明显轻，YouTube 老歌尤其轻。不是播放器随机变音量，是源文件母带电平差太大 + App 原样播放。

**实测**（63 首 YouTube + 4 首抖音）：integrated LUFS 从 **-21.3 到 -5.8**，差 15.5 dB；真峰值普遍 +0～+3 dBTP，已经削波。抖音那批 -6～-12，所以对比之下 YouTube 老歌更轻。

**方案**：离线测一次，播放时给这一首加固定增益（ReplayGain / Sound Check 思路），不做实时 AGC。

- 目标 **-14 LUFS**，真峰值上限 **-1 dBTP**；采样峰值 +2 dB 作为真峰值保守估计。
- 测量：EBU R128 / BS.1770，K 加权（48kHz 标准系数）+ 100ms 能量块 ×4 成 400ms 块 + 绝对门限 -70 LUFS + 相对门限 -10LU。
- 播放：衰减走 `AVMutableAudioMixInputParameters.setVolume`；**需要提升时不能走 audioMix，Apple 明确限制 0…1**，改用极简 `MTAudioProcessingTap` 乘增益。
- 开音效时：把响度 dB 并进 `EffectProcessor` 的 `extraGainDB`，和预设输出增益相加，不额外加一级。
- 缓存：`Documents/audio-analysis.json`（id → LUFS / peak / fileSize），文件大小变了就作废重测。
- 触发：下载入库后测一次；启动/回前台 `backfill` 老条目（2 并发，不挡播放）；首次播放未测的条目先按原声放，下次播放生效。

**代码落点**：

- `Services/LoudnessAnalyzer.swift`（纯测量，可命令行单测）
- `Services/LoudnessNormalization.swift`（缓存 + 增益 tap）
- `Services/MediaPlayer.swift` 的 `refreshAudioMix` / `refreshLoudness`
- `Services/ConversionService.swift` 的 `backfillLoudnessIfNeeded`
- `Views/SettingsView.swift` 的「音量均衡」开关（键 `audio.normalization.enabled`，默认开）

**坑（都踩过）**：

- ⚠️ **`AVAudioMix` 的 volume 只能是 0…1**（Apple 文档原文 "must be between 0.0 and 1.0"）。想提升轻歌必须用 tap；Volta 那类播放器直接 `min(linear, 1.0)` 是“只衰减”策略。
- ⚠️ **Codex 沙箱里 AVAssetReader / AVAudioFile 会报 -11800 或 `CheckClientFormatSet()`**，不是代码错；命令行验证要 `require_escalated` 在沙箱外跑。
- ⚠️ 测量必须重采样到 48kHz，才能直接用标准 K 加权系数；用 44.1k 系数会偏。
- ⚠️ **别在播放中途第一次测完就改增益**，会有可闻跳变；下载时/启动时测好，下次播放生效。
- ⚠️ 真峰值估计宁保守勿激进：`samplePeak + 2dB`，提升后 projected TP ≤ -1 dBTP。实测误差 ±0.4dB，但提升方向仍有足够余量。
- ⚠️ 和音效 tap 共用 `AVPlayerItem.audioMix` 时只能有一个 mix；用同一个 `AVMutableAudioMixInputParameters` 同时挂 `audioTapProcessor` 和 volume，别分别覆盖。
- ⚠️ 纯增益场景不要走音效链，否则低频限幅/软削波会改动态；只有开了音效时才把 `extraGainDB` 并进 `outputGain`。

**验证**：

- 单测：`swiftc -O -parse-as-library Services/LoudnessAnalyzer.swift main.swift -o lufstest`，用真实文件对比 `ffmpeg -af loudnorm=print_format=summary`，误差应 ≤0.2dB。
- 真机日志：`./tools/d2m.sh logs D2M_DEBUG=1 D2M_SKIP_CLIPBOARD=1 D2M_AUDIO_FX=off D2M_PLAY=<标题片段>`，应出现 `响度：... 增益 -7.1 dB` 和 `响度：《...》压低 -7.1dB` / `提升 +3.0dB`。
- 2026-11-13 实测：`_B8RaLCNUZw` -17.63 LUFS → +2.97dB；`XwxLwG2_Sxk` -6.88 → -7.12dB；62 首缓存，最轻 -21.27、最响 -5.76。

## 底部栏与键盘（iOS 26）

- 资料库底部是 `LibraryBottomBar` 三栏（播放列表 / 播放 / 设置），播放页底部也是三栏（资料库 / 播放 / 设置）；都用 `safeAreaInset(edge: .bottom)`，中心播放键是 58pt 描边圆。排序放顶部菜单，转视频放设置；播放页的上一首/下一首只走上下滑，不要再回加按钮。
- 2026-12-10 起 **滚动玩偶 `ScrollBeastView` 和迷你播放条 `PlayerBar` 已删除**；不要按旧文档恢复，也不要用 `tabViewBottomAccessory` 空占位。
- ⚠️ **不要给键盘加 `.keyboard` 位置的「完成」按钮**：它会和底部栏挤在同一片区。`TextEditor` 在 `List` 里靠 `.scrollDismissesKeyboard(.immediately)` 收键盘就够。

## 粘贴即自动下载

- 界面不做识别：`ConversionService.autoSubmit(from:)` 返回结构化 `SubmitOutcome`（`queued` / `downloaded` / `running` 计数），视图只用它拼一行结论，并按 `hasLink` 决定清不清输入框、要不要提示「没识别到链接」。
- 触发用 `.task(id: input)`：输入一变就重跑，天然防抖（450ms 后提交），不用手写 Timer。识别到链接就清空输入框并收起键盘，让用户直接看到下面跑起来的任务。
- 去重要分两种，缺一不可：**正在下载**按 `sourceURL` 比 `jobs`；**已经下过**按 `sourceURL` 比资料库。后者需要 `MediaItem.sourceURL` —— 可选字段，旧 `library.json` 缺这个键会解成 nil（实测确认向后兼容），只是老条目无法参与去重。
- 📌 **2026-10-19 起页面只留输入框**：按钮（「粘贴链接」/「清空」）和整段页脚提示都撤了。「粘贴会自动下载、锁屏和后台都能播、YouTube 收费」这些是**功能说明**，不该当界面文字挂着 —— 相关口径改由设置页与确认框承担。副作用：底部那行结论（「已开始下载 2 条」）没有「清空」可点了，别再加回去除非用户要求。

## 剪贴板识别 → 确认框（圆圈倒计时）

- 打开 App / 切回前台识别剪贴板，落点 `Services/ClipboardReader.swift` + `ConversionService.checkClipboard()`。
- 先用**不需要授权**的元数据筛：`changeCount` 变了 且 `hasStrings`/`hasURLs`，才真去读内容。iOS 16 起读 `UIPasteboard.general.string` **必然弹系统授权框**，没有静默 API；所以「值不值得读」必须靠元数据先判。不管读没读到都先记下 `changeCount`，否则被拒后每次启动都再弹一次，变成骚扰。
- 只认认得的域名：`LinkScanner.recognizableURLs(in:)` 抠链再按 `MediaSource.of(url)` 过滤（抖音 + YouTube 两家）。复制个 B站/淘宝链接打开 App 不该弹框（确认了也只会下失败）。域名要按 `host == 域名` 或 `host.hasSuffix("." + 域名)` 比，**别用 `contains`**，否则 `douyin.com.evil.example` 会被当成抖音。
- 确认框**不能用 `.alert`**：系统弹窗只有一排按钮，塞不下「外圈倒计时环 + 圈里一个按钮」，按钮标题也不能跟着秒数实时变（倒计时会卡在初始值）。落点 `Views/ClipboardConfirmView.swift`：外圈 `Circle().trim` 倒计时环，圈里是唯一的按钮「忽略」，不点就 5 秒后自动入队。含 YouTube 的批量在这里把价格写在脸上（约 ¥0.5/首）——这是**花钱前的最后一道预告**。
- ⚠️ **别给框里的按钮加 `role: .cancel`**：那个角色接的是系统「取消」动作，配在这个自定义框上没有好处。
- ⚠️ **`checkClipboard()` 要挡住重复推送**：启动时 `.task` 和 `scenePhase` 转 `.active` 会各调一次，同一批链接被推第二个 prompt 的话倒计时会从头再来、界面也会抖。判断用 `prompt.id != clipboardPrompt?.id`。
- ⚠️ **倒计时不能只靠 `.task {}` 的初始值**：用 `.task(id: prompt.id)`，且进任务先 `remaining = countdownSeconds` 复位一次，否则同一个 prompt 被重新推上来时会拿着上一轮的 `0` 秒立刻重复下载。
- 想真机看一眼这个框：`D2M_CLIPBOARD_DEMO=1`（`ClipboardReader.demoText`）喂一段**真实分享文本**，后面的抠链接/去重/弹框全走真实代码路径（比直接塞一个假 prompt 可信）。里面的链接是故意不存在的短链，倒计时真跑了也只会失败、不会往资料库里塞东西。用法：
  `xcrun devicectl device process launch --device <UDID> --terminate-existing --console --environment-variables '{"D2M_CLIPBOARD_DEMO":"1","D2M_DEBUG":"1"}' <bundleID>`

## 粘贴入口的坑（按钮已撤，坑还在）

页面现在**没有**「粘贴链接」「清空」按钮（2026-10-19 撤掉，连 `ConvertView.paste()` 一起删了）：粘链接靠自动识别，输入框留 `TextEditor` 的长按「粘贴」。这段留着是因为**同样的坑以后加任何「从剪贴板读」的入口都会再犯**：

1. `UIPasteboard.general.string` 在用户**拒绝过系统粘贴授权**之后会一直返回 nil（iOS 16 起系统框点过「不允许」就记住了）→ 静默无反应。要提示「可能被拒绝了粘贴授权（设置 → Music → 从其他 App 粘贴 → 允许），或者剪贴板里不是文字」。
2. 剪贴板里不是文本（图片、文件）时同样是 nil。
3. 粘进来的内容和输入框里**现有的一模一样**时，`input` 没变 → `.task(id: input)` 不触发 → 看着就像按钮坏了。这种情况要自己直接提交一次。

- 提交入口统一到 `submit(_:)`：手输（`.task(id:)` 防抖）、剪贴板自动识别都走它，结论口径只有一套。别照旧名去找 `paste()`。
- 结论文案里要把「跳过」两个字写出来：「N 条已在资料库，跳过」比「N 条已在资料库」更能回答用户心里那句「我这次没重复提交吧」。

## 文本解码（标题里的 `\u002F`）

- ⚠️ `JSONSerialization.jsonObject(with:)` **默认不接受顶层是字符串片段**，必须带 `options: [.fragmentsAllowed]`；少了它，解 JSON 字符串永远返回 `nil`，标题就一直显示成 `开车\u002F健身`（旧代码就是这个毛病，`?? raw` 兜底把未解码文本直接展示出来了）。
- 分享页的 desc 有时被转义**两层**：解一层后仍残留 `\u002F`，所以 `JSONEscapes.decode` 最多解三层、解不动就停（`Services/JSONEscapes.swift`）。
- 老索引里的标题要**就地迁移**（`MediaLibrary.migrateTitles()`），否则为了改一个标题得重下整条视频。

## 并发下载（一次粘多条）

- 一次可粘贴多条分享文本：`LinkScanner.allURLs(in:)` 抠出全部 `https://` 链接、去重、去掉结尾中文标点；两个抽取器都是 **actor**，凭证与 Cookie 池在多任务间天然串行，网络等待可交错，所以并行下载是真并行。
- 并发规则集中在 `Services/ConcurrencyGate.swift`（纯 Foundation，不碰下载实现与 UI）：`limit`（最低 1）、`takeStartable()` 取当前可启动的任务（先到先跑、不超过上限）、`finish()` 释放名额。`ConversionService.pump()` 只负责「取任务 → 起 Task → 跑完回来 `finish()` 再 `pump()`」。
- 并发数用户可调并持久化：`ConversionService.concurrencyOptions = [1,2,3,4,6]`，默认 3，键 `conversion.maxConcurrent`，改完立刻重排。
- ⚠️ `@Published var maxConcurrent` 的 `didSet` **在 `init` 里赋值时不会触发**，所以 `init` 里必须再显式 `gate.limit = initial` 一次，否则持久化的并发数不会生效。
- 提交时按 `sourceURL` 与「在处理中的任务」去重，避免同一链接重复下载。
- 视图只展示 `runningCount` / `waitingCount`（不要用 `activeCount - waitingCount` 这种推导口径）。

## 命名与图标

- 显示名在工程里：`ios/Music/Music.xcodeproj/project.pbxproj` 的 `INFOPLIST_KEY_CFBundleDisplayName`（Debug/Release **两处**都要改），不是 Info.plist。
- 图标规范：**淡粉背景 + 深莓色连梁双八分音符**。源文件 `design/appicon.svg`，出图 `rsvg-convert -w 1024 -h 1024 design/appicon.svg -o design/appicon-1024.png`，再拷到 `Assets.xcassets/AppIcon.appiconset/icon-1024.png`。
- 画法要点：音符各部件共用 `gradientUnits="userSpaceOnUse"` 的渐变，否则每个矩形/椭圆各自映射渐变、拼接处会出现接缝；符干顶端要藏进连梁里，否则露出圆头；整体用 `transform="translate(...) scale(1.28)"` 居中放大。
- 改名后必须重新构建并重装；`devicectl` 安装**不会自动重启**已在运行的 App，装完要 `--terminate-existing` 启动一次才看得到新界面。

## 提交信息纪律：不出现第三方品牌名

- 适用范围：`~/MusicApp` 和 `~/.agents/skills` 两个仓库的 **commit message 标题 + 正文**，以及 tag 说明、release notes。用户 2026-10-28 明确要求。
- 一律不写第三方音乐 / 内容平台的品牌名，中英文、大小写、有无空格都算：`网易云音乐`、`网易云`、`douyin`、`抖音`、`TikTok`、`apple music`、`applemusic`、`AppleMusic`、`QQ音乐`、`酷狗`、`Spotify` 等同类。
- 换成中性说法：描述参考行为用「参考播放器」「唱盘式」「持续旋转」；描述来源用「来源站」「短视频站」「短链」；描述系统能力用「系统播放器」「系统媒体控制」。
- 原因：仓库是公开的，commit 历史推出去就改不回来；品牌名混进历史会造成归属 / 商标误解，也和 App 现名「Music」的口径不一致。
- 自查：push 前先 `git log -1 --format=%B` 回读标题和正文；`git commit -m` 的正文同样算，别只检查标题。
- 已经 push 出去的旧提交不要为了改文案 force-push，除非用户明确要求。

## 打开 App 自动续播 / 切歌接位置

收听位置**按条目分开存**（`playback.positions` = `[条目id: 秒数]`），不是只存「最后那一首的位置」——只存一个的话，切走再切回来就从头了。另存 `playback.lastItemID` 用来回答「冷启动该放哪首」。

- 冷启动：`resumeLastPlayback(from:)`（只在 `RootView` 的 `.task` 里调）读出「上次那首」→ `play(items:startIndex:)`。**不自己 seek**，接位置统一由 `startCurrent` 里的 `restorePosition` 负责，两处都 seek 会互相打架，而且那一刻 `duration` 还没加载出来。切回前台不续播——否则「暂停着切走、回来被强行放起来」，正在放的那首也会被打断。
- 切歌也接位置：换到哪一首，就把它上次听到的地方接上（`restorePosition`），所以「听一半跳到别的歌、再切回来」不用重听。
- ⚠️ **放完自动跳下一首要传 `restoringPosition: false`**。手动切歌（按钮/遥控）传 `true`，自动续播传 `false` —— 一首刚放完，下一首该从开头起，把下一首拉到二十分钟处是惊吓不是贴心。时间观察者里的自动下一首是直接 `index += 1; startCurrent(restoringPosition: false)`，**不能**直接调 `next()`。
- ⚠️ **存档「正要离开的那首」必须在 `currentID` 被改写之前**（`startCurrent` 开头就 `savePosition()`）。位置是挂在 `currentID` 上的，换掉之后就再也取不到了。
- ⚠️ **续播必须先读存档、再调 `play()`**。`play()` 会走 `startCurrent()`，那里有一发「切歌即存档」，会把「当前条目 = 这一首、位置 = 0」写回去。先 play 再读，读到的永远是刚被覆盖的 0 —— 表现为**续播永远从头开始**，日志里是 `存档续播点：0s / 254s` 紧跟着 `上次没听到 1 秒，从头放`。实测抓过这个。
- 存档点三个，缺一个就会丢：① `startCurrent()` 开头（切歌即存档）；② 播放器的 `.paused` 分支；③ 时间观察者里每 5 秒兜底一次（进程被直接杀掉，走不到 ①②）。进后台（`scenePhase == .background`）也要存一次，那是被系统回收前最后的回调。
- ⚠️ 定位那一刻**不能用 `seek(toSeconds:)`**：它按 `progress` 算，而 `duration` 在条目加载完之前是 0（`MediaItem.durationSec` 也是可选），会直接 return。要直接落绝对秒数（`seekDirectly(toSeconds:)`）。
- 停在片尾（`elapsed >= duration - 1`）存档要记 0：这样一首放完、用户按上一首回去，它是从头放的，而不是又跳到结尾；下次续播也不会一进去就「已经放完」。`restorePosition` 里还有第二道闸防旧数据。
- 接位置的门槛是 **1 秒**：比这更短说明上次基本没听，从头放更符合直觉。
- 上次那首被删了就退回第一首——用户要的是「打开就有声」，不是「精确回到某首」。
- 顺序不能反：`.task` 里先 `adoptExternalMedia()` 再 `resumeLastPlayback(from: library.items)`，不然刚收进来的外部文件还不在 `items` 里，续播找不到。
- 旧版本的单条存档键 `playback.lastElapsed` 在 `init()` 的 `migrateLegacySavePoint()` 里并进表、随即删掉，所以升级那一刻不会白丢一次位置。

## 同一个链接不会重复下载（去重）

四层，都在 `ConversionService.enqueue`（`occupiedKeys()` 的顺序就是优先级）：

1. **同一批内的重复**：一条链接在一段文本里出现两次，静默去重。
2. **正在跑的任务**：队列里 `state.isActive`（`queued` / `running`）已占住这个键 → 跳过，计 `running`。
3. **已在资料库**：下过的 → 跳过，计 `downloaded`。
4. **下过、后来又被删了**：见下面「删了也记得」——也跳过，但在结论里点名。

⚠️ **键不能是 URL 原串，必须是「同一条内容」的标识**（`MediaSource.dedupeKey(for:)`）。同一个 YouTube 视频能贴成 `youtu.be/ID`、`www.youtube.com/watch?v=ID`、`music.youtube.com/watch?v=ID`、挂一串 `?si=` 跟踪参数、`/shorts/ID` —— 原串当键就是五个键，**开五次 Apify run、同一首歌扣五份钱**。所以 YouTube 一律收敛到视频 ID（复用 `YouTubeExtractor.videoID(of:)`）。

- 抖音短链（`v.douyin.com/xxx`）离线还原不出作品 ID（要请求一次跳转），只能退一步规范化 URL：域名小写、去掉 `www.`、去掉查询串和结尾斜杠。**路径大小写必须保留** —— 短链路径是区分大小写的 base62 码，转小写会把两条不同的链接并成一条、直接少下一首。
- 资料库里存的是当初那次的 URL 原串，所以**查库时也要过一遍同一个键函数**，否则「上次是短链、这次是长链」照样重复下。`MediaLibrary.contains(sourceURL:)` 那个按原串比的旧方法已经删掉了 —— 别再加回来，两套口径必然对不上。
- 确认框上要**提前**说清楚（`ConversionService.status(for:)` → `ClipboardPromptStatus`）：几条已在库、几条正在下、这次实际新下几条。它和入队**共用同一套键**，所以预告的数字和点下去的结论必然一致；各算一套就会出现「框上说不会重复下，点完却真又下了一遍」。全都下过时不倒计时（数 5 秒然后什么都不做，比直接说明白更让人犯嘀咕），圈里按钮变「知道了」。
- **失败的任务不算占位**：允许重贴重试，这是有意为之。

### 删了也记得（第 4 层，防的是「悄悄再花一次钱」）

删掉一首歌、之后又贴同一条链接：要是什么都不记得，YouTube 那条会**重新开一次 Apify run、重新扣一次钱**，而用户压根没被问过。所以 `MediaLibrary.delete(_:)` 顺手把链接记进 `Documents/library-history.json`（`DeletedLink`：只存 `sourceURL` / `title` / `deletedAt`，一条几十字节，上限 200 条），下回来时 `register(...)` 再把这条记录清掉。

- **默认不重下**，只在结论里报「N 条下过又删了，没重下」，并在「转视频」页给一个「重新下载这 N 条」按钮 —— 想重下必须用户**明确点一下**（`ConversionService.redownload(_:)` → `enqueue(urls:redownloading: true)`，只有它会放行 `.deleted`）。
- 确认框里也按同一套口径写，并指向「到『转视频』页点一下重新下载」。不然用户看到「都下过了」会一头雾水：明明刚删掉。
- 记的是**键**不是原串（`MediaLibrary.dedupeKey(of:)` 和 `MediaSource.dedupeKey(for:)` 同一套），所以删时贴的是短链、重贴换成另一种写法照样认得出。
- 真机验证不用花一分钱：往设备的 `library-history.json` 里塞一条**假抖音链接**的记录，再用 `D2M_YT_URL` 传这条链接 —— 第 1、2 次应当「新入队 0 / 下过又删了 1」，随后 `submitDemoLinkIfRequested()` 会自己走一遍重下，日志打「重下自检：要求重下 1 条 → 新入队 1，通过」。验完记得把那个文件写回 `[]`，别留假记录。

### 资料库索引不能被清掉

`library.json` 一丢，所有 `sourceURL` 就没了 —— 去重全失效，上面几层保护一次全拆掉。两道闸：

- **解码失败不覆盖**：`load()` 把坏文件改名成 `library.json.corrupt-<时间戳>` 留证，并让 `indexLoadedOK = false`；`persist()` 于是拒绝写「索引没读成功 + 当前为空」这个组合 —— 那多半是「解码失败后 items 被清空」的样子，不是用户真把歌删光了，写下去就是抹记录。
- 每次成功加载都另存一份 `library.json.bak`。
- `Documents/` 系统**不会**清（只有 `tmp/`、`Library/Caches/` 会被清），默认也进 iCloud/iTunes 备份；真正的风险只有「删除 App」和索引损坏。

## 被其他 App 拉起播放（App Intent）

Music 用 `AudioStartingIntent` 暴露了「播放音乐」动作，外部 App 通过
`shortcuts://run-shortcut?name=播放音乐` 触发；`openAppWhenRun=false`，不会把 Music 界面带到前台。

两个必须做对的地方：

- `ConversionService.shared`：后台唤起时 SwiftUI 的 `App` 还没构造，`current` 是 nil，
  intent 必须能按需建出实例，否则只会看到 `service=nil`、点按钮没反应。
- `NSUserActivityTypes = [INPlayMediaIntent]`：不写的话 `INInteraction.donate()` 报
  `not supported by this app`，App Selection 拿不到数据。

完整链路、四个坑、排障日志格式见 `~/.agents/skills/airpods-heart-rate-ios/SKILL.md`
「从心率 App 拉起 Music 播放（跨 App）」。

### 快捷指令动作清单

2026-11-17 起 Music 暴露两个 AppIntent，都可直接在系统「快捷指令」里选到：

- 「播放音乐」`PlayMusicIntent`：沿用原有 `AudioStartingIntent` 语义。
- 「随机播放音乐」`ShuffleMusicIntent`：先 `player.setMode(.shuffle)`；当前没有曲目时
  从曲库起播，已有当前曲目时直接继续播放，不重置进度。两个动作都显式
  `openAppWhenRun = false`，不会把 Music 界面带到前台。

验证方式与上文相同：构建产物 `Metadata.appintents/extract.actionsdata` 里应能同时看到
两个 intent，且 `ShuffleMusicIntent` 带 `com.apple.link.systemProtocol.AudioStarting`。
组合用法见 airpods skill 的「快捷指令一键组合」。

主屏长按「随机播放音乐」是另一套 `UIApplicationShortcutItem`：静态写在 `Info.plist`，
回调走 `MusicSceneDelegate`，最终调用 `MusicQuickAction.shufflePlay()`，和
`ShuffleMusicIntent` 共用同一份逻辑。`AppDelegate.configurationForConnecting` 负责把
SwiftUI 的 scene delegate 换成能接快捷操作的那个；**不要自己 create window**，窗口和内容
仍由 SwiftUI 管理。验证 delegate 是否生效的办法见 airpods skill 的「主屏长按快捷操作」。

## 验证归档

- 取流：真机取不到时，先在本机用 Swift 命令行版喂同一条链接复现，再判断是接口问题还是 App 问题。
- 并发：`swiftc -O Services/ConcurrencyGate.swift main.swift -o gatetest` 直接单测闸门（上限、FIFO、去重、取消、名额释放）+ 计时（3 并发跑 6 条约 2 轮，实测加速 2.95x）。
- 进度换算：`swiftc -O Services/DouyinExtractor.swift main.swift -o progresstest` 单测 `FetchProgress.fromBytes`（`expected=-1` → `fraction=nil` 且上报字节；`expected=0` 不产生 NaN；超额夹到 1.0）。
- 只有 `main.swift` 那个文件名能放顶层语句；其它文件名必须 `@main struct X { static func main() }`，否则报 `expressions are not allowed at the top level`。
- 真机诊断：`DEVICECTL_CHILD_D2M_DEBUG=1 xcrun devicectl device process launch --console --terminate-existing --device <UDID> <bundleID>`，App 里 `D2M_DEBUG=1` 时才打印 `[music]` 取流/下载细节（默认关闭）。
- ⚠️ **`MusicDebug.log` 必须 `fflush(stdout)`**：`devicectl --console` 下 stdout 是块缓冲的管道，进程被 kill（`timeout`、`--terminate-existing`）时最后几行还在缓冲区里，日志会缺掉最关键的那几行 —— 看起来就像「这段代码根本没执行」，很容易顺着这个假象去查错地方。
- ⚠️ **截图里读小字别硬猜**：确认框这类半透明 `Material` 卡片，像素取样分不出「环的颜色」和「卡片本身透出的背景色」（实测卡片的青色调来自背景透色，不是控件颜色）。要判断行为就让代码自己把结论打进日志，别靠肉眼看 3 像素高的字。
- 真机跑自检演示：`tools/d2m.sh logs D2M_JUMP_DEMO=1` / `D2M_MODE_DEMO=1` /
  `D2M_PREVIEW_DEMO=1` / `D2M_SWIPE_DEMO=1`（脚本会把开关转成设备侧要的 `DEVICECTL_CHILD_` 前缀）。
- **播放页滑动切歌用 `D2M_SWIPE_DEMO=1` 验**（`PlayerView.runSwipeDemoIfRequested()`）：进入播放页后每 2 秒走一步「下一首 → 下一首（队尾绕回队首）→ 上一首 → 上一首（队首绕回队尾）」，日志应出现四步 `滑动演示`，曲目顺序应完整绕回。它和手势调用同一组 `goToNextTrack()/goToPreviousTrack()`，用来验证切歌和循环逻辑；模拟器里如果鼠标事件被全屏终端挡住，不要硬点，用这个演示。
- ⚠️ **续播/切歌这类「要点一下才能看到」的行为，用 `D2M_JUMP_DEMO=1` 验**（`MediaPlayer.runJumpDemoIfRequested()`，`RootView` 的 `.task` 里调）：自动「听 6 秒 → 切下一首 → 再 6 秒 → 切回上一首」，全走真实链路。**别直接把 `previous()` 写进演示** —— 它带「播放 3 秒内才真切歌」的规矩，6 秒后调它只会回到本首开头、什么都验不到，要直接 `index -= 1; startCurrent(restoringPosition: true)`。实测输出：`存档《1小时…》：933s` → `切歌续播：《1小时…》从 933s 接上`，正好接回离开的那一刻。
- 截真机屏幕（不用 WebDriverAgent）：**`devicectl` 没有截图子命令**，用 pymobiledevice3：
  `python3 -m pymobiledevice3 developer dvt screenshot /tmp/x.png`。
  - ⚠️ 这条以前写成 `xcrun devicectl device capture screenshot --device …`，**是假的**：
    `xcrun devicectl --help` 只有 device / diagnose / list / manage 四层，`device` 下面
    没有 `capture`，敲下去得到的是 `Error: Unknown option '--device'`（`capture` 不存在，
    所以 `--device` 被当成了 `device` 这一层的选项）。两台机器（Xcode 26.0.1 / 27.0）都没有。
  - pymobiledevice3 **只装在 mini 上**，而且是系统 python3.9 的用户级安装，
    所以 `command -v pymobiledevice3` 找不到它 —— 探测要用
    `python3 -m pymobiledevice3 version`（这台 Mac 上没有，得 `pip3 install --user`）。
    手机插在 mini 上，所以截图走远端。
  - iOS 17+ 上它会自己退到 userspace tunnel（日志里一行
    `Trying again over a no-root userspace tunnel`），不用手动开 tunneld。
  - ⚠️ **锁屏/黑屏时 iOS 照样返回一张尺寸正常的 PNG**，只是内容全白/全黑。
    不查证就会把「截到一片白」当成截图成功，然后看图的人以为 App 白屏了。
    `tools/d2m.sh shot` 会解压 PNG 数一下原始像素的取值种类，纯色（≤4 种）就点破。
- 安装：`devicectl install` 成功后必须再 `process launch` 一次，才算「装完能跑」。**但装之前先确认没有正在跑的下载**（见「通用：命令行构建并安装到真机」第 6 条）—— 安装会终止 App；新版虽会在下次启动把中断任务显示成可重试失败，但 YouTube 已经花钱开了 run 的那次仍然白花。
- ⚠️ 真机**远程点击不可靠**：WebDriverAgent 这类远程控制方案依赖设备已信任开发者证书，证书没信任时直接起不来，反复重试很费时（每次探测约 20 秒）。命令行能稳定做到的是**安装、启动、截图**；凡是要点一下才能看到的（点歌、看迷你条、收键盘）就请用户手点，然后自己截图核对。

## 灵动岛 / 锁屏：自建 Live Activity 的场景契约（2026-12-10 最新）

> 本节**覆盖** 2026-10-29 的「用系统 Now Playing，不要自建 Live Activity」旧定案。旧定案只保留在 git 历史里，不再作为本 App 的实现方向。

### 用户明确的目标形态（改这块必须同时满足）

1. **回到桌面**：Music 灵动岛显示为「左侧 Music 图标」+「右侧专辑封面」，**两段分开**。
2. **打开拼多多 / 骑行等非音频 App**：Music 仍在播放，灵动岛继续保持「左图标 + 右封面分开」。
3. **打开其他有声音的 App**：别的 App 接管播放后，**Music 灵动岛不显示**。
4. **点暂停后离开 Music**：无论回到桌面还是切到其他 App，**立即结束 Music 灵动岛**；暂停态只允许留在 Music 前台。

四张目标截图（原图在作者本机 skill 的 `assets/dynamic-island-*.png`，公开副本不放图；不许只改代码不改图）：

- `dynamic-island-1-home.png`：桌面，左图标 + 右封面分开
- `dynamic-island-2-non-audio-app.png`：打开非音频 App，两段继续分开
- `dynamic-island-3-audio-app.png`：打开有声音的其他 App，Music 岛收起
- `dynamic-island-4-paused.png`：暂停后回到桌面，Music 岛不显示

对应可交互 mock：`~/MusicApp/mocks/dynamic-island-scene.html`。

### 实现口径

- 灵动岛由自建 `MusicLiveActivity` 扩展 + `PlaybackLiveActivityController` 渲染；不要退回「只靠系统 Now Playing」。
- `MediaPlayer.syncLiveActivity()` 先判断 `AVAudioSession.sharedInstance().isOtherAudioPlaying`：为真时直接 `end()`，不要继续 update。
- 监听 `AVAudioSession.interruptionNotification`：`.began` 结束 Music 岛；`.ended` 回前台/恢复播放源时再 `refreshLiveActivity()`。
- 监听 `AVAudioSession.silenceSecondaryAudioHintNotification`：secondary audio 开始让位，结束再恢复。
- **不要**在 `scenePhase.background` 一律结束活动：拼多多/骑行这类非音频 App 打开时，播放中的 Music 岛必须保留。
- `MediaPlayer` 维护 `isAppForeground`：`syncLiveActivity()` 仅在 `isPlaying || isAppForeground` 时更新；暂停且已进后台就 `end()`。
- `scenePhase.background` 时，若已暂停立即 `end()`；播放中不结束。`scenePhase.active` 回前台只在播放中补一次 `refreshLiveActivity()`，暂停态不要重新弹岛。
- 重装 App 后 `Activity.activities` 里可能还有旧活动：同步时先接管已有活动，避免重复 request。
- 封面仍用 72pt JPEG 且压到 ≤1.5KB；`ContentState` 的 Data 会按 Base64 膨胀，超过约 4KB 时 update 可能静默不生效。

### 系统限制（必须如实告知）

- ActivityKit 只控制「活动是否存在」和内容，**没有 API 强制 iOS 按两个胶囊拆开**。拆分/合并由系统决定。
- 这三张图是目标形态。真机如果又出现「合并成一个胶囊」，按回归处理，不要把它当成可接受结果。
- 自建 Activity 仍会让锁屏同时出现系统 Now Playing 卡 + 自建卡。这是当前为了「左图标 + 右封面」接受的取舍；若以后要求锁屏单卡，必须重新做产品决策。
- 动画封面仍按 `MPNowPlayingInfoProperty3x4AnimatedArtwork` + 静态 `MPMediaItemPropertyArtwork` 回退处理；不要为了灵动岛把静态封面拿掉。

### 每次改动的强制检查

- 只要动了 Live Activity、Now Playing、`AVAudioSession`、`scenePhase`、播放源切换、灵动岛样式，**必须同时更新上面的四张目标图和 `mocks/dynamic-island-scene.html`**。
- 必须真机回归四个状态：桌面 → 拼多多/骑行 → 有声音的其他 App → 暂停后回桌面/切其他 App。
- 验证顺序：Music 播一首 → 回桌面看两段是否分开 → 开拼多多/骑行看是否仍分开 → 开汽水音乐/其他音频 App 看 Music 岛是否收起 → 回到 Music 点暂停 → 回桌面并切骑行，确认 Music 岛消失。
- 不能只凭「编译通过」判定完成；必须在真机上看上述四个状态。

## 歌词同步：版本差自动对齐，禁止手动微调（2026-10-30 定规）

**用户明确要求（2026-10-30 原话意思）：播放页不许出现 `−0.5 / −0.1 / +0.1 / +0.5` 或「版本差 17s」这类提示；版本对不齐由 App 自动检查和调整，不要再让用户手动。** 以后改歌词只加自动逻辑，不加手动控件；这条优先于任何「成熟播放器都交给用户微调」的参考结论。

**结论：歌词「快一行 / 慢一行」几乎都是 LRC 版本和音频版本不一致，不是解析器坏了。** MV 版音频比录音室版长出来的那段基本都在前面（前奏/对白），所以整条时间轴平移「音频时长 − 歌词自带版本时长」即可对齐。

### 自动对齐（唯一在用的方法）

`Services/LyricsStore.swift`：

```swift
private static func autoDelay(_ lyrics: Lyrics, audioDuration: Double) -> TimeInterval {
    guard lyrics.isSynced, let source = lyrics.sourceDuration, source > 0,
          audioDuration > 0 else { return 0 }
    let gap = audioDuration - source
    guard gap > 8 else { return 0 }        // 8s 内算同版本，不动
    return min(gap, 60)                    // 正数 = 歌词整行延后，60s 封顶
}
```

- `load()` 里每次播放现算，不落 `UserDefaults`：同一份歌词永远得到同一个偏移，不存在「上次调过」这种状态
- 点歌词跳转必须用 `line.time + delay`，否则会跳到比这句更早的位置（2026-10-30 修）
- `index(at:delay:)` 内部是 `time + 0.12 - delay`
- 播放页不再有任何偏移控件；`LyricDelays.swift`（手动偏移持久化）已删

### 前提：歌词必须带版本时长

- `Models/Lyrics.swift` 的 `sourceDuration` 存 LRCLIB 行的 `duration`，随歌词一起落盘；老缓存没有这个字段 → `nil` → 不平移，`repairAll` 会重取一次补上
- `Services/LyricsSync.swift` 的 `versionGap()` 是同一口径：`|sourceDuration − 音频|`
- `repairAll` 只在 gap ≤ 20s 时跳过；大于 20s 的重取（可能选错歌），重取后仍差就交给播放时自动平移
- ⚠️ 改过解析/选词/字段后必须把 `LyricsProvider.cacheVersion` 加一；批量修复节流 key `lyrics.repair.lastRun.vN` 也要加一，否则旧缓存原样返回，表现为「改了没生效」

### 口径与阈值（审计用）

- 音频时长：真机 `Documents/library.json` 的 `durationSec`
- 歌词末行：`Library/Application Support/Lyrics/<base64(item.id)>.json` 的 `lyrics.lines[-1].time`；同一 envelope 里有入库时识别出的 `artist` / `track` / `duration`，能直接核对「这歌词按什么搜来的」
- 判定：
  - `|sourceDuration − 音频| > 8s` → 版本不同，自动平移
  - `末行 > 音频 + 10s` → 存的是加长版时间轴，确定错，重取
  - `尾部 > 45s` → 待核（有些歌本来有长尾奏）
  - 正常应 ≤ 4s

2026-10-30 实测（49 首有缓存）：

- 《空心》295.7s vs 歌词版本 279s → 自动平移 **16.7s**
- 《退後》302.5s vs 歌词版本 261.5s → 自动平移 **41.0s**
- 4 首确认不同版本，其余 ≤3.1s；纯文本歌词（无时间轴）不高亮、不需要偏移

### 工具：`scripts/lyrics_audit.py`

```bash
python3 scripts/lyrics_audit.py              # 只审计真机缓存，不联网
python3 scripts/lyrics_audit.py --lrclib     # 回查 LRCLIB 定性版本差（每首限速，49 首约 2–3 分钟）
python3 scripts/lyrics_audit.py --local --device <UDID>   # 手机直连本机时
```

- 只读：`xcrun devicectl device copy from` + `scp`，不写设备
- 配置按「命令行 > 环境变量 > `~/.config/d2m/env`」：`D2M_REMOTE` / `D2M_REMOTE_DEVICE` / `D2M_APP_ID`，不写死设备值
- 有确认不同版本时退出码为 1
- 先决条件：手机已连接 + **解锁 + 亮屏**，否则 `devicectl` 报 `CoreDeviceError 4016`
- 想直接看自动平移量：复用同一套 `pull_remote()` 拉缓存，`lyrics.sourceDuration` 与 `library.json` 的 `durationSec` 相减即可

### 排查顺序（别跳步）

1. `lyrics_audit.py` 看末行/尾差 → 挑出可疑的少数几首
2. `--lrclib` 确认是不是版本时长差（这一步的结果就是自动平移依据）
3. 需要看音频本身：拉 `Documents/Video/<fileName>` 后
   `ffmpeg -t 45 -i x.mp3 -af silencedetect=noise=-42dB:d=0.5 -f null -`
4. 真机日志：`./tools/d2m.sh logs` 里搜 `歌词：版本差 .* 已自动对齐`

### 真机验证的两个固定手法（2026-10-30 新增）

PUA / WebDriverAgent 在这套环境里**连不到这台手机**（手机挂在 mini 上，本机没有 USB 设备），所以不要指望点屏幕验证。改用：

```bash
./tools/d2m.sh deploy --yes D2M_DEBUG=1 D2M_SKIP_CLIPBOARD=1 D2M_PLAY=<标题片段>
./tools/d2m.sh logs D2M_SKIP_CLIPBOARD=1 D2M_PLAY=<标题片段> | grep 歌词
./tools/d2m.sh shot /tmp/check.png
```

- `D2M_PLAY=<标题片段>` 是 `RootView` 里的真机验证入口：走用户点列表同一条 `service.play(item)`（整库队列），再 `isExpanded = true` 打开播放页。不另开播放路径，所以能验证真实队列下的上一首/下一首
- 日志里应出现 `歌词：版本差 17s，已自动对齐` / `歌词：版本差 41s，已自动对齐`
- 截图核对法：拿界面上的进度秒数 `T`，算 `T - delay`，去缓存里找「最后一个 time ≤ T - delay」的行，必须就是高亮行。2026-10-30 实测：空心 65s → 48.3s → 46.96「跌到渾身 是傷疤」；退後 217s → 176s → 172.31「缺氧過後的愛情…」，都对得上
- 界面验收同时确认：**没有 ± 按钮、没有「版本差 Ns」提示条**

### 两个容易漏的连带点

- 点歌词跳转用 `line.time + delay`，不是 `line.time`（否则跳早 offset）
- 第一句之前 `index(at:delay:)` 返回 `nil`，不返回 0：MV 版前奏可能几十秒，提前点亮首句会被当成「已经开唱」。此时系统卡副标题退回歌手名（`nowPlayingSubtitle`），不是占位 "Music"

### 已试过、不要再走的三条路

- **静音检测推 offset**：真实 MV 多数 0.8–1.2s 就进音乐，没有「标题卡空白」，推不出偏移
- **音频起音包络 × 歌词时间轴互相关**：峰值落在 −8 ~ −28s 且互相矛盾，是噪声不是信号
- **让用户手动 ± 微调**：已按用户要求在 2026-10-30 全部删除，不要再加回来

### 本 App 的落点

- 解析：`Models/Lyrics.swift`（`[offset:±ms]` 折进时间、`index(at:delay:)`、`sourceDuration`）
- 自动平移：`Services/LyricsStore.swift` 的 `autoDelay()`
- 下载时同步：`Services/LyricsSync.swift`（入库后 `prepare(for:)` → 识别歌手/歌名 → LRCLIB → `Application Support/Lyrics/<id>.json`）
- 选词：`Services/LyricsProvider.swift` 的 `pick(rows:duration:rawTitle:)`（时长 + 歌手名命中；只按时长会挑中他人现场版）
- 渲染：`Views/LyricsView.swift`（只负责滚动/高亮/点击跳转，不含任何偏移控件）
- 核对样例：《空心》envelope 里 `artist=光澤`、`track=空心`、33 行、首行 13.94s、末行 246.09s、`sourceDuration=279`

## 手机里的下载内容 → MP3 + 拆分 + 歌曲名（`scripts/phonemusic`）

把手机 Music 沙盒里已下载的条目拉到本机，转 MP3、写 ID3 歌曲名、把超长条目切成多段（便于续听）。纯 `ffmpeg`/`ffprobe` + `devicectl`，零第三方依赖。

```bash
~/.agents/skills/music-iphone-app/scripts/phonemusic all   # pull + process
```

- 子命令：`pull`（只拉取）· `process`（只处理 `raw/`）· `tag`（只按 `state.json` 重写歌曲名）· `status` · `list`
- 幂等：源文件已是 MP3 不转码；时长 ≤ 阈值当单曲不拆；已处理且未变更跳过；标签已一致不重写。重复跑只做该做的。
- 产物：`<root>/raw/Video/`（原始 MP4）· `<root>/mp3/`（整轨 MP3）· `<root>/split/<标题>/<标题>.partNN.mp3`（分段）· `state.json`（处理清单）
- 歌曲名走 ID3v2.3：`title` = 标题（分段为 `标题 (P1/4)`）· `album` = 标题（同一合集的分段自动归到一张专辑）· `track` = `i/n` · `comment` = 来源抖音 ID + 原始文件名
- 可变项全部走参数或同名环境变量，不写死：`--root`/`PHONEMUSIC_ROOT`（默认 `~/Music/from-iphone`）· `--split-seconds`/`PHONEMUSIC_SPLIT_SECONDS`（默认 1800）· `--split-threshold`/`PHONEMUSIC_SPLIT_THRESHOLD`（默认 = split-seconds）· `--bitrate`/`PHONEMUSIC_MP3_BITRATE`（默认 192k）· `--bundle`（默认 `<BUNDLE_ID>`）· `--device`（默认自动取第一台物理 iPhone）· `--no-tag` · `--force-tag`
- 分段按目标时长**均分**：`n = max(2, round(时长 / 目标))`，切点 `= 时长 / n`。别用固定 `-segment_time`，否则 60.1 分钟会切成 30min+30min+5s 的尾巴。
- 标题来自沙盒 `Documents/library.json` 的 `title`；索引里 `id` 和 `fileName` 是两套键，取标题要按 `fileName` 的 stem 匹配——按 `id` 查会 miss，退化成 UUID 文件名。
- 落盘标题做文件名净化（`/`→`_`、去控制字符、截 120 字）；ID3 里的 `title` 保留原字符。
- ⚠️ 给整轨 MP3 写标签会刷新它的 mtime，所以「是否已拆分」必须用 `state.json` 里的 `planSeconds` + `parts` 判断，**不能**比 mtime，否则每轮都会重切一遍。
- 前置：手机已连接 + **解锁 + 亮屏**。否则 `devicectl` 报 `CoreDeviceError 4016`，`list devices` 里设备状态是 `unavailable`；只有真连上才显示 `available (paired)`。
- 拉取是只读的：只 `devicectl device copy from` App 沙盒的 `Documents/Video`，不写手机。

## 分段音频的段号（P1/4）

- `phonemusic` 用 `ffmpeg -f segment` 切分，段号**默认 0 起**：产物是 `<标题>.part00.mp3`、`part03.mp3`……（实测确认），而它写进 ID3 的 `track`/`title` 是 `P1/4`…（1 起）。**两者差一**：解析文件名拿到的是原始段号，展示成 `P` 号要 +1。落点 `ios/Music/Music/Models/Segments.swift`。
- 列表副标题的统一口径在 `MediaLibrary.subtitle(for:)`（列表 / 继续播放卡 / 全屏播放页三处共用，别再往 `MediaItem` 上挂第二份）。总段数按**库内同前缀条目**统计，所以 `P2/4` 的含义是「这个合集在库里一共 4 段」，不是「源文件一共切了几段」；库里只有一段时不标，免得全是噪音。
- 分段文件要出现在资料库里，得放进 App 沙盒的 `Documents/Video`（`adoptExternalFiles()` 启动时收录）：
  `xcrun devicectl device copy to --device <UDID> --domain-type appDataContainer --domain-identifier <BUNDLE_ID> --user mobile --source <目录或文件> --destination Documents/Video`
  （`phonemusic` 的 `pull` 是只读的，没有反向推送子命令；`--source` 传目录是递归的。）
- `Segments.parse` 是纯 Foundation，可命令行单测：`swiftc -O Models/Segments.swift main.swift -o segtest`（注意它只依赖 Foundation，编译时把 `extension MediaItem/MediaLibrary` 那两段剪掉即可，`main.swift` 才能放顶层语句）。

## 注意

- 仅个人学习自用；视频版权归原作者，不要二次发布。
- 硬编码约束：UA、清晰度候选、超时、端口、ID 等可变项都在 `DouyinConfig` / 配置里，不要把某条链接或某次抓包的固定值写进实现。
