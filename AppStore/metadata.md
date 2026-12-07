# App Store 文案 · Store Metadata

复制到 App Store Connect 对应的栏目。括号里是该栏目的字数上限，`python3 AppStore/check.py` 会检查长度。关键词用英文逗号分隔，不加空格。

| 栏目 | 填写 |
|---|---|
| 隐私政策网址 Privacy Policy URL | https://waytrace.cn/privacy.html |
| 技术支持网址 Support URL | https://waytrace.cn/#support |
| 营销网址 Marketing URL（可选） | https://waytrace.cn/ |
| 主要类别 Primary Category | 旅游 Travel |
| 次要类别 Secondary Category | 健康健美 Health & Fitness |
| 年龄分级 Age Rating | 4+（所有问题都选“无”） |
| 版权 Copyright | 2026 lxyeternal |

---

## 简体中文（主要语言）

### 名称 Name（30）
漫迹

### 副标题 Subtitle（30）
全天自动记录你走过的路

### 宣传文本 Promotional Text（170）
不用打开，不用记得按开始。漫迹在后台记下你走过的每一条路、停留的每一个地方，一键从相册点亮你去过的城市和国家，每年为你整理一份足迹故事。

### 关键词 Keywords（100）
足迹,轨迹,旅行,地图,点亮,城市,国家,省份,旅程,定位,记录,时间线,年度报告,里程碑,徒步,散步,相册,打卡

### 描述 Description（4000）
不用打开，不用记得按开始。你走过的路，漫迹都替你记着。

漫迹在后台全天记录你的足迹：走过的路线、停留的地点、去过的城市和国家，一天一天攒成一张只属于你的地图。

【自动记录】
• 口袋里的手机就够了，走路、骑车、开车、坐飞机自动区分，用不同颜色画在地图上
• 停留几分钟就记成一次到访，自动认出是哪家店、哪个景点、哪座城市
• 时间线按“停留 → 路上 → 停留”排开，每个地点带上你在那里拍的照片
• 三档精度可选，静止时自动省电；国内地图自动纠偏

【从相册点亮过去】
• 扫描相册里照片和视频的拍摄地点，补上以前去过的所有地方
• 同一天同一座城市自动合并，已经记录过的不会重复
• 照片只在手机上读取，不会被上传或复制

【你去过的世界】
• 点亮地图：中国 34 个省级行政区和世界各国，一眼看到去过哪里
• 国家页：每座去过的城市一团光，标着待了几天
• 成百上千次到访按“同一城市的连续几天”自动整理，按年份浏览
• 自动从足迹里找出过去的旅行，一键收进旅程

【有仪式感的时刻】
• 第一次到达新的国家和省份，按住点亮，国旗落下、撒下彩纸
• 23 枚插画奖牌，铜、银、金、铂金分级
• 年度足迹：发光的城市地图、转动的地球、走过的脚印、落在地图上的国旗，最后是一张可以分享的海报

【Apple Watch】
• 打开就是地图：你的位置、今天的路线
• 不带手机也能记录徒步、跑步和骑行，保存为体能训练
• 表盘复杂功能：今天走了多远、现在在哪

【只属于你】
漫迹没有自己的服务器。你的轨迹、地点、旅程和照片只保存在你的设备和你自己的 iCloud 中，开发者看不到。没有广告，没有第三方追踪。

关于耗电：后台持续使用定位会增加耗电，漫迹会在你静止时自动降低定位频率，你也可以在设置里随时暂停记录或选择省电模式。

### 此版本的新增内容 What's New（4000）
新增
• 一段移动可以拆成两段，前后各设出行方式，比如先开车、后骑车。
• 新的出行方式“火车”：高铁和火车不再被当成飞机。

调整
• 出行方式按整趟出行来判断：地铁停站、骑车等红灯、开车堵车都算同一段，不会再切出一段步行。
• 火车要从火车站出发或到达火车站，并连续几分钟保持时速 120 公里以上；飞机要从一个机场飞到另一个机场。
• 信号中断不再直接当作地铁：起点和终点都在车站附近才算地铁。
• 景点只算走过去的：坐地铁、公交、开车路过不再打卡。普通景点要在 50 米以内；公园、湖、古镇这类大景区放宽到 300 米，但要在里面走过一段路。
• 删除一段轨迹前会说明无法恢复，并提示可以改出行方式或拆成两段。
• 暂停按钮更大、更好点；全屏地图底栏的公里数不再折成几行；打开“减弱动态效果”后，记录中的绿点不再闪动。

修复
• 在一个地方待久了再出门，路线不再从门口一条直线连到几公里外：一动身就重新打开 GPS。
• 坐地铁时信号中断，不再被当成在那里停留，也不会提示“新景点”。

---

## English (U.S.)

### Name (30)
Waytrace - Footprint Journal

### Subtitle (30)
Your footprints, all day long

### Promotional Text (170)
No need to press start. Waytrace remembers every road you take and every place you stop, lights up your past from your photos, and tells your year as a story.

### Keywords (100)
footprint,travel,journal,map,places,cities,countries,trips,location,timeline,visited,diary,walk,hike

### Description (4000)
No need to open it, no need to press start. Waytrace remembers every road you take.

Waytrace records your day in the background: the routes you travel, the places you stop, the cities and countries you visit, growing day by day into a map that is yours alone.

RECORDS ITSELF
• The phone in your pocket is enough. Walking, cycling, driving and flying are told apart and drawn in their own colours
• Stay a few minutes and it becomes a visit, named by shop, sight, city and country
• A timeline of your day, each place with the photos you took there
• Three precision levels and automatic power saving when you're still

LIGHT UP YOUR PAST FROM PHOTOS
• Scans where your photos and videos were taken and fills in everywhere you've been
• One visit per city per day, and nothing recorded twice
• Photos are read on your iPhone only, never uploaded or copied

THE WORLD YOU'VE SEEN
• Light-up map of China's provinces and every country in the world
• Country pages with each city you visited glowing, and how many days you spent there
• Thousands of stops grouped into visits of consecutive days, browsable by year
• Finds the trips already in your history and keeps them with one tap

MOMENTS WORTH MARKING
• Your first time in a new country or province: press and hold to light it up as the flag drops and confetti falls
• 23 illustrated medals in bronze, silver, gold and platinum
• Year in Footprints: a glowing map of your cities, a turning globe, a trail of footprints, flags on the map, and a poster to share

APPLE WATCH
• Opens to a map of where you are and today's route
• Record hikes, runs and rides without your phone, saved as workouts
• Complications for today's distance and where you are now

YOURS ALONE
Waytrace has no server of its own. Your tracks, places, trips and photos stay on your devices and in your own iCloud. The developer can't see them. No ads, no third-party tracking.

About battery: continued use of location in the background can decrease battery life. Waytrace lowers the location rate when you're still, and you can pause recording or choose a power-saving mode at any time.

### What's New (4000)
New
• Split a stretch of travel in two and give each part its own way of travelling, such as a drive and then a bike ride.
• A new way of travelling, Train: high-speed and other trains are no longer taken for flights.

Changed
• The way you travelled is worked out over the whole journey: a subway at its stations, a bike at red lights and a car in a jam stay one ride, with no stray walks cut out of them.
• A train has to start or end at a railway station and hold 120 km/h for several minutes; a flight has to run from one airport to another.
• A lost signal no longer means subway by itself: it's a subway only when both ends are near a station.
• Sights count only when you walked there: passing one on the subway, a bus or in a car no longer checks it in. An ordinary sight has to be within 50 m; parks, lakes and old towns reach 300 m after a walk around them.
• Before deleting a stretch, the app says it can't be undone and that you can change the way of travelling or split it instead.
• Larger pause buttons; the distance on the full-screen map no longer breaks over several lines; with Reduce Motion on, the recording dot holds still.

Fixed
• Leaving after a long stay no longer draws a straight line from the door to somewhere kilometres away: GPS comes back on as soon as you set off.
• Losing the signal on the subway no longer counts as a stay there or brings a "new sight" notice.

---

## 繁體中文

### 名稱 Name（30）
漫跡 - 足跡記錄

### 副標題 Subtitle（30）
全天自動記錄你走過的路

### 宣傳文字 Promotional Text（170）
不用打開，不用記得按開始。漫跡在背景記下你走過的每一條路、停留的每一個地方，一鍵從相簿點亮你去過的城市和國家，每年為你整理一份足跡故事。

### 關鍵字 Keywords（100）
足跡,軌跡,旅行,地圖,點亮,城市,國家,旅程,定位,記錄,時間軸,年度回顧,里程碑,健行,散步,相簿,打卡,護照,印章

### 描述 Description（4000）
不用打開，不用記得按開始。你走過的路，漫跡都替你記著。

漫跡在背景全天記錄你的足跡：走過的路線、停留的地點、去過的城市和國家，一天一天攢成一張只屬於你的地圖。

【自動記錄】
• 口袋裡的手機就夠了，走路、騎車、開車、搭飛機自動區分，用不同顏色畫在地圖上
• 停留幾分鐘就記成一次到訪，自動認出是哪家店、哪個景點、哪座城市
• 時間軸按「停留 → 路上 → 停留」排開，每個地點帶上你在那裡拍的照片
• 三檔精度可選，靜止時自動省電

【從相簿點亮過去】
• 掃描相簿裡照片和影片的拍攝地點，補上以前去過的所有地方
• 同一天同一座城市自動合併，已經記錄過的不會重複
• 照片只在手機上讀取，不會被上傳或複製

【你去過的世界】
• 點亮地圖：中國 34 個省級行政區和世界各國，一眼看到去過哪裡
• 國家頁：每座去過的城市一團光，點一下就能打開那座城市
• 成百上千次到訪按「同一城市的連續幾天」自動整理，按年份瀏覽
• 自動從足跡裡找出過去的旅行，一鍵收進旅程

【有儀式感的時刻】
• 第一次到達新的國家和省份，按住點亮，國旗落下、撒下彩紙
• 入境出境自動蓋章，集齊省份印
• 年度足跡：發光的城市地圖、轉動的地球、走過的腳印，最後是一張可以分享的海報

【Apple Watch】
• 打開就是地圖：你的位置、今天的路線
• 不帶手機也能記錄健行、跑步和騎行，儲存為體能訓練
• 錶面複雜功能：今天走了多遠、現在在哪

【只屬於你】
漫跡沒有自己的伺服器。你的軌跡、地點、旅程和照片只儲存在你的裝置和你自己的 iCloud 中，開發者看不到。沒有廣告，沒有第三方追蹤。

關於耗電：在背景持續使用定位會增加耗電，漫跡會在你靜止時自動降低定位頻率，你也可以在設定裡隨時暫停記錄或選擇省電模式。

### 此版本的新增內容 What's New（4000）
新增
• 一段移動可以拆成兩段，前後各設出行方式，比如先開車、後騎車。
• 新的出行方式「火車」：高鐵和火車不再被當成飛機。

調整
• 出行方式按整趟出行來判斷：地鐵停站、騎車等紅燈、開車塞車都算同一段，不會再切出一段步行。
• 火車要從火車站出發或到達火車站，並連續幾分鐘保持時速 120 公里以上；飛機要從一個機場飛到另一個機場。
• 訊號中斷不再直接當作地鐵：起點和終點都在車站附近才算地鐵。
• 景點只算走過去的：坐地鐵、公車、開車路過不再打卡。一般景點要在 50 公尺以內；公園、湖、古鎮這類大景區放寬到 300 公尺，但要在裡面走過一段路。
• 刪除一段軌跡前會說明無法復原，並提示可以改出行方式或拆成兩段。
• 暫停按鈕更大、更好點；全螢幕地圖底欄的公里數不再折成幾行；開啟「減少動態效果」後，記錄中的綠點不再閃動。

修正
• 在一個地方待久了再出門，路線不再從門口一條直線連到幾公里外：一動身就重新開啟 GPS。
• 坐地鐵時訊號中斷，不再被當成在那裡停留，也不會提示「新景點」。

---

## 日本語

### 名前 Name（30）
Waytrace - 足あと記録

### サブタイトル Subtitle（30）
歩いた道を、一日中自動で記録

### プロモーションテキスト Promotional Text（170）
アプリを開かなくても、記録ボタンを押さなくても大丈夫。Waytraceは通った道と立ち寄った場所をすべて記録し、写真から訪れた都市や国を灯し、一年をひとつの物語にまとめます。

### キーワード Keywords（100）
足あと,ライフログ,旅行,旅,地図,マップ,位置情報,記録,タイムライン,訪問,都市,国,散歩,ハイキング,パスポート,スタンプ

### 説明 Description（4000）
アプリを開かなくても、記録ボタンを押さなくても大丈夫。あなたが歩いた道は、Waytraceが覚えています。

Waytraceはバックグラウンドで一日中あなたの足あとを記録します。通ったルート、立ち寄った場所、訪れた都市と国。一日ずつ積み重なって、あなただけの地図になります。

■ 自動で記録
• ポケットのiPhoneだけで十分。徒歩、自転車、車、飛行機を自動で見分け、色分けして地図に描きます
• 数分とどまれば訪問として記録し、お店や名所、都市を自動で認識します
• タイムラインは「滞在 → 移動 → 滞在」の順に並び、それぞれの場所にそこで撮った写真が添えられます
• 精度は3段階。止まっているときは自動で省電力に

■ 写真から過去を灯す
• 写真やビデオの撮影地を読み取り、これまでに訪れた場所を補います
• 同じ日の同じ都市はひとつにまとめ、記録済みの場所は重複しません
• 写真はiPhone上で読み取るだけで、アップロードやコピーはしません

■ あなたが訪れた世界
• 点灯マップ：中国の34の省級行政区と世界の国々。どこへ行ったかがひと目でわかります
• 国のページ：訪れた都市がひとつずつ光り、タップするとその都市が開きます
• 何百、何千もの訪問を「同じ都市での連続した日々」にまとめ、年ごとに振り返れます
• 足あとから過去の旅を見つけ出し、ワンタップで旅にまとめます

■ 心に残る瞬間
• 新しい国や省に初めて着いたら、長押しで点灯。国旗が降りて紙吹雪が舞います
• 入国と出国で自動的にスタンプ。省の印も集められます
• 一年の足あと：光る都市の地図、回る地球、歩いた足あと、そして共有できるポスター

■ Apple Watch
• 開けばすぐに地図。現在地と今日のルート
• iPhoneがなくてもハイキング、ランニング、サイクリングを記録し、ワークアウトとして保存
• コンプリケーションで今日の移動距離と現在地を表示

■ あなただけのもの
Waytraceは独自のサーバを持ちません。ルート、場所、旅、写真はあなたのデバイスとあなた自身のiCloudにのみ保存され、開発者は見ることができません。広告もサードパーティによるトラッキングもありません。

バッテリーについて：バックグラウンドで位置情報を使い続けると、バッテリーの消費が増えることがあります。Waytraceは止まっているときに位置情報の更新頻度を自動で下げます。設定からいつでも記録を一時停止したり、省電力モードを選んだりできます。

### 新機能 What's New（4000）
新機能
• 一つの移動を二つに分け、それぞれに移動手段を設定できます。たとえば車のあとに自転車。
• 新しい移動手段「電車」：新幹線や列車が飛行機と見なされなくなりました。

変更
• 移動手段は移動全体で判断します：地下鉄の停車、自転車の信号待ち、車の渋滞は一つの移動のまま。途中に徒歩が紛れ込みません。
• 電車は駅を出発または駅に到着し、時速120km以上を数分間続けたときだけ。飛行機は空港から空港への移動だけです。
• 電波が途切れただけでは地下鉄になりません。出発地と到着地の両方が駅の近くのときだけ地下鉄です。
• 名所は歩いて訪れたときだけ記録されます：地下鉄、バス、車で通り過ぎても記録されません。一般の名所は50m以内、公園・湖・古い町並みなどの広い名所は300m以内で、中を少し歩いたときです。
• 移動を削除する前に、元に戻せないことと、移動手段の変更や分割もできることを表示します。
• 一時停止ボタンが大きく押しやすくなりました。全画面マップ下部の距離が何行にも折り返されなくなりました。「視差効果を減らす」がオンのとき、記録中の点が点滅しません。

修正
• 長く滞在したあとに出かけると、家の前から数km先まで直線で結ばれる問題。出発するとすぐGPSが再開します。
• 地下鉄で電波が途切れると、そこに滞在したと見なされ「新しい名所」と通知される問題。

---

## App 隐私（App Privacy）

在 App Store Connect › App 隐私 中：

- **是否收集数据**：选择“否，我们不从此 App 中收集数据”。
  - 理由：所有数据只在设备上和用户自己的 iCloud 私有数据库中，开发者无法访问；Apple 的规定中，只存在用户自己 iCloud 中、开发者不能访问的数据不算“收集”。
- 如果审核要求按数据类型填写，则：精确位置、健康与健身、照片或视频、姓名、电子邮件、用户 ID — 全部“不用于追踪”“不与用户身份关联”，用途为“App 功能”。

## 审核备注 Review Notes（4000，英文）

Waytrace records the user's routes all day in the background. This is the core feature of the app: the timeline, the map, visited cities and countries, trips and the yearly summary are all built from it. That is why the app asks for "Always" location access. It asks for "While Using" first and explains on the onboarding screen why "Always" is needed; the app still works for manual recordings with "While Using".

Battery: the app uses CLLocationUpdate.liveUpdates with CLBackgroundActivitySession, lowers accuracy when the device is still, and lets the user pause recording or choose a power-saving mode in Settings.

All data stays on the device and in the user's own iCloud private database (SwiftData + CloudKit). There is no server and no account is required. Sign in with Apple is optional and only fills in the profile name.

Photos: "Light Up from Photos" reads only the location and date of photos on the device to create visits; no photo is uploaded.

Camera: the visa wallet (Footprints > Passport > Visa Wallet) can read a visa with the camera. Text is recognised on the device; no image is saved or uploaded. Visas can also be entered by hand.

HealthKit: steps and walking distance are read for statistics; recordings from Apple Watch are saved as workouts.

Parallel Footprints is optional and needs the user's consent. It shares a summary of footprints only with friends the user invites, through CloudKit sharing.

To try the app without walking around: Settings > Light Up from Photos fills in places from the photo library; recorded days appear after a short walk.

## 截图

- iPhone 6.9 英寸（1320 × 2868）：`AppStore/screenshots/zh-Hans/`、`zh-Hant/`、`en/`、`ja/`，各 8 张 JPEG，按文件名顺序上传。
- Apple Watch：需要真机或手表模拟器截图，见 `AppStore/TESTFLIGHT.md`。
