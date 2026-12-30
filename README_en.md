<p align="center">
  <img src="docs/images/icon.png" width="120" alt="Waytrace icon">
</p>

<h1 align="center">Waytrace · 漫迹</h1>

<p align="center">
  <b>No need to open it, no need to press start. It remembers every road you take.</b><br>
  An all-day footprint tracker for iPhone and Apple Watch: the roads you take each day, the places you stop, the cities and countries you visit,<br>
  growing year by year into a map of your own.
</p>

<p align="center">
  <img alt="iOS 26+" src="https://img.shields.io/badge/iOS-26%2B-black?logo=apple">
  <img alt="watchOS 26+" src="https://img.shields.io/badge/watchOS-26%2B-black?logo=apple">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI%20%C2%B7%20SwiftData-F05138?logo=swift&logoColor=white">
  <img alt="iCloud" src="https://img.shields.io/badge/data-your%20iCloud%20only-0A84FF?logo=icloud&logoColor=white">
  <img alt="No third-party dependencies" src="https://img.shields.io/badge/dependencies-none-34C759">
  <img alt="License" src="https://img.shields.io/badge/license-noncommercial-orange">
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6827694426"><img src="https://img.shields.io/badge/App%20Store-Download%20free-0D96F6?style=for-the-badge&logo=appstore&logoColor=white" height="40" alt="Download on the App Store"></a>
  <a href="https://waytrace.cn"><img src="https://img.shields.io/badge/Website-waytrace.cn-1d2550?style=for-the-badge&logo=safari&logoColor=white" height="40" alt="Waytrace website"></a>
</p>

<p align="center">
  Now on the App Store: open the link on your iPhone, or search for <b>“漫迹”</b> (the listing’s name) in the App Store. Free in China mainland, Hong Kong, Macao, Taiwan, Japan, the US, Singapore and Malaysia; requires iOS 26 or later; the Apple Watch app installs along with it. The app speaks Simplified Chinese, Traditional Chinese, English and Japanese.
</p>

<p align="center">
  <a href="README.md">简体中文</a> · English · <a href="CHANGELOG_en.md">Changelog</a>
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6827694426"><img src="docs/images/hero/en/1.jpg" width="180" alt=""></a>
  <a href="https://apps.apple.com/app/id6827694426"><img src="docs/images/hero/en/2.jpg" width="180" alt=""></a>
  <a href="https://apps.apple.com/app/id6827694426"><img src="docs/images/hero/en/3.jpg" width="180" alt=""></a>
  <a href="https://apps.apple.com/app/id6827694426"><img src="docs/images/hero/en/4.jpg" width="180" alt=""></a>
  <br>
  <a href="https://apps.apple.com/app/id6827694426"><img src="docs/images/hero/en/5.jpg" width="180" alt=""></a>
  <a href="https://apps.apple.com/app/id6827694426"><img src="docs/images/hero/en/6.jpg" width="180" alt=""></a>
  <a href="https://apps.apple.com/app/id6827694426"><img src="docs/images/hero/en/7.jpg" width="180" alt=""></a>
  <a href="https://apps.apple.com/app/id6827694426"><img src="docs/images/hero/en/8.jpg" width="180" alt=""></a>
</p>

<p align="center">
  <a href="#-records-itself">Recording</a> ·
  <a href="#-trips">Trips</a> ·
  <a href="#-the-world-youve-seen">Places</a> ·
  <a href="#-passport-and-stamps">Passport and stamps</a> ·
  <a href="#-visa-wallet">Visa wallet</a> ·
  <a href="#-parallel-footprints">Parallel footprints</a> ·
  <a href="#-places-for-a-lifetime">Places for a lifetime</a> ·
  <a href="#-travel-blind-box">Travel blind box</a> ·
  <a href="#-moments-that-make-you-pause">Moments</a> ·
  <a href="#-home-screen-widgets">Widgets</a> ·
  <a href="#-apple-watch">Apple Watch</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="CHANGELOG_en.md">Changelog</a> ·
  <a href="#under-the-hood">Under the hood</a>
</p>

---

## 🗺️ Records itself

<p align="center">
  <img src="docs/images/day-en.jpg" width="190" alt="A day's route">
  <img src="docs/images/timeline-en.jpg" width="190" alt="Timeline">
  <img src="docs/images/replay-en.webp" width="190" alt="Route replay">
  <img src="docs/images/stats-en.jpg" width="190" alt="Stats">
</p>

| | |
|---|---|
| **Two ways to record** | **All day**, so every outing has its route; or **only when you ask**, using location only after you press Start, with no "Always" permission needed. Switch any time in Settings. |
| **Pause any time** | One tap pauses until you tap Resume, or let it come back by itself in an hour, three hours or tomorrow morning. While paused, or in manual-only mode when nothing is being recorded, location isn't used at all and the location arrow doesn't stay on screen. |
| **How you got there** | The iPhone's motion coprocessor, step count and your speed tell walking, running, cycling, driving, subway, train and flying apart, each drawn in its own colour. It looks at the whole journey: a subway at its stations, a red light or a jam stay one ride. A train starts or ends at a railway station, and a flight runs between two airports. A stretch with no signal is filled in from the phone's own motion history and drawn dashed; it's a subway only when both ends are near a station. (From 1.1.2) |
| **Where you were** | A few minutes in one place becomes a stay, named as the shop, sight, city and country it is. When it gets one wrong, change it yourself: home, school, work, a sight, a mall, a restaurant, a café, nightlife, a park, a museum, entertainment, sports, lodging, medical or transit, each with its own icon; change it once and later visits to the same spot follow. How long a stop has to last to count as a visit can be set in Settings, from 5 to 30 minutes. |
| **Easy on the battery** | Location sleeps while the phone is still. After ten minutes in one place GPS turns off entirely, replaced by a 150 m geofence that wakes it when you leave. In the background the stats are worked out at most every five minutes, not after every stretch saved. |
| **Timeline** | Each day runs down a fine line: the times in the margin, each place a node on it with the photos you took there, and each journey a single line saying how you went, how far and how long, with the route traced beside it. Turn on Past Routes to see the roads you've taken around there on other days, beneath today's. A journey that arrives after midnight belongs to the day it set off, which then ends at the home or hotel it reached; a night at home or in a hotel shows on both days. Where recording broke off, Add a Route appears: between two places, in the middle of a journey, where a route stops well short of the next place, or over midnight, with the start, end, times and way of travel filled in from either side. Walking, cycling and driving follow the roads, others are a straight line, dashed on the map, and the route joins the ones before and after it when they're the same way of travel. While you add it, the day's record shows faintly on the map; the start and end are two pins to put down with a tap or drag, and near a recorded track they settle on it and fill in the time. Touch and hold a break to let it be. (Breaks found by themselves from 1.1.8) |
| **Change a visit's times, merge two** | When the arrival or departure isn't right, tap Edit on the place's page to change it, as far as the places and routes before and after allow. One time at a place recorded as two visits can be merged there too, keeping the notes and photos of both. (From 1.1.9) |
| **Route replay** | Tap Replay on the map of a day or a trip: the map moves in to the first street, then goes the whole way with you. You're a figure walking or running in step, a cyclist pedalling, a car with its lights on, a subway or train whose cars follow one another round the bend, a boat or a plane, and it turns the way the road turns. A line of amber light stays behind it and each place appears as you reach it; at the end the map climbs back to the whole route. Time spent standing still is skipped. Pause it, drag the bar, or move the map as it plays. (Redesigned in 1.2.0) |
| **Told when recording stops** | If iOS closes Waytrace while it is recording on the move, or you swipe it away, a notification comes within about 15 minutes and opening it carries on; a pause longer than two hours gets one reminder too. Turn it on under Notifications in Settings; it needs location access set to Always. (From 1.1.0) |

**Bring back the past from Photos**: the places your photos and videos were taken fill in where you went before the app existed. New users can do it in the last step of onboarding or from the Trips tab, and the passport opens as the years of stamps land. Run it again any time from Settings; only new places are added. Everything is read on the phone; photos are never uploaded.

**Bring back past routes from Health** (from 1.0.9): outdoor walks, runs, rides and other workouts that an Apple Watch or another app saved to Health come in as tracks with their routes, so the distance from before you installed Waytrace counts in Stats, Every Road and the year in review. It's in Settings › Data; time that is already recorded is skipped, so it is safe to run again.

**Bring tracks from other apps**: GPX tracks import as they are, cleaned of drift, and the places you stopped along them stamp the passport; the CSV that footprint recorders export imports directly too, with no need to convert it to GPX (from 1.1.0).

**Add a place you've been** (from 1.1.0): for somewhere you went before Waytrace and have no located photo of, search for a city, sight or place in Settings › Data and pick the day; it becomes a visit that lights up its city, province and country like the ones you record.

**Backup and restore** (from 1.1.9): in Settings › Manage Data, save your tracks, visits, trips, photos, visas, passport style and places to go as one `.waytrace` file that you keep. On a new phone, pick the file, or open it from Files, to restore; only missing records are added, and what you have stays as it is. The file shows where you've been and your document numbers and isn't encrypted, so keep it somewhere only you can see.

**Export a daily timeline (JSON)**: in iPhone Shortcuts, add Waytrace's Export Daily Timeline action, choose a date (leave it blank for today), then use Save File to save the result to a folder you choose. A daily automation can re-export yesterday and today, replacing each date's file to account for overnight stays and late sync. Exact coordinates, addresses, notes, photos and place names are omitted by default; you can opt in to custom place names. Privacy zones remain excluded. The JSON is a snapshot of saved stay and movement intervals: gaps are unknown, and overlapping intervals must not be summed directly. Visits recalled from photos or entered manually have no reliable duration and are excluded.

The file is named `Waytrace-Timeline-YYYY-MM-DD.json` and currently has `schemaVersion` 1. `date` and `timeZone` identify the device's local calendar day; `dayStart`, `dayEnd`, `coveredUntil` and `generatedAt` are ISO 8601 timestamps. Each item in `entries` contains `type` (stay or move), `start`, `end`, `durationSeconds` and `source`. Stays also have `category`, `isOpen` and optional `placeLabel`; movement has `movementMode`. The stay source can be recorded, importedTrack or unknown; a movement source of track does not distinguish locally recorded and imported tracks. Missing data, privacy zones and not-yet-saved records are not evidence of inactivity. Changing the device's time zone can change the exported interval for the same date.

---

## 🧳 Trips

<p align="center">
  <img src="docs/images/trips-en.jpg" width="190" alt="Trips found">
  <img src="docs/images/trip-en.jpg" width="190" alt="A trip">
</p>

- **Past trips found for you**: runs of days more than 80 km from home, saved as a trip in one tap.
- **More than one home** (from 1.2.1): in Settings › Home, put where you live, your hometown or your parents' place, under any name you like. Going back to any of them is no trip, while going somewhere from there still is; trips you kept that were only going home can be removed here all at once.
- **Asked when you land** (from 1.1.4): away from home, Today offers to start a trip from when you arrived in that city; flying to another country mid-trip, it offers to close that trip and start a new one from landing; back home, it offers to end the trip, with the way back counted in; remembered only once home, the outing can still be saved as a finished trip in one tap. A place a trip already holds isn't offered again. Nothing changes until you tap.
- A trip gathers those days' routes, places and photos; add notes, export GPX, make a share card or a postcard.
- Hikes, runs and rides can be recorded on their own at high precision, with Apple Watch recording heart rate and saving a workout.
- **Workouts** (from 1.1.0): the hikes, walks, runs and rides you record and those imported from Health are kept together on the Trips page, with how many, how far and how long at the top and filters for the kind and the year.

---

## 🌏 The world you've seen

<p align="center">
  <img src="docs/images/places-en.jpg" width="170" alt="Places">
  <img src="docs/images/immersive-globe-en.jpg" width="170" alt="The immersive globe">
  <img src="docs/images/places-rows-en.jpg" width="170" alt="Passport, visa wallet, places for a lifetime and the blind box">
  <img src="docs/images/country-en.jpg" width="170" alt="Country page">
  <img src="docs/images/routes-en.jpg" width="170" alt="Every road">
</p>

- **One night sky**: Places opens on a globe, with your countries, cities, sights and days written beneath it. Countries are shown by their flags and cities as satellite views; the passport and stamps, the visa wallet, Places for a Lifetime and the blind box each have a row. Sights can be filtered by the lifetime lists or by country, with the number in each, and together with search. The figures under the globe switch between World and China, with how much you have explored (of 243 countries and regions, or of China's 391 cities) and how far you have travelled, in times around the Earth or across China (from 1.1.0).
- **The immersive globe**: tap the globe, or pull down at the top of the page, for the Earth full screen. From far out it shows lights and flags, with the countries you've visited outlined; closer, city names and the routes you travelled, and a tap on a city flies into it; closer still, the places one by one, with a photo where there is one, each opening its page.
- **Countries and regions**: filter by continent (All · Asia · Europe…), search, and sort by days, most recent or earliest, so a long list never means endless scrolling.
- **Provinces & Cities** (from 1.2.1): switch to China and tap the line that says how much of it you've explored. Every province is there with its cities, the ones you've been to lit up. Tap one you haven't to add a visit from before you had the app.
- **Country pages**: the country outlined (the app draws no borders for mainland China, Hong Kong, Macao or Taiwan), each city you visited a glow of light, then the country's entry stamps and every city's stamp.
- **Every visit**: grouped as runs of days in one city. A long history shows a year at a time, with a twelve-month bar chart on top; tap a month to jump to it.
- **Every road**: the night map sits on the Stats tab itself. Switch between week, month, year and All and the roads follow; pinch to zoom with two fingers. Tap its corner, or switch All Places to Routes, for the full map, where every road you've travelled lies. Streets you take every day glow brighter with each pass; a one-off detour is a faint stroke. See today, this week, this month, this year, everything or an earlier year, and filter by walking, cycling, driving and flying. The stretch being recorded right now is drawn too, with the distance and days totted up below. Years of tracks are drawn at three levels of detail, so the map still pans smoothly. You can also choose a start and end to the minute, or narrow it to one country, province or city, with each visit listed beside it with its dates, days and distance; pick one to see that visit alone (from 1.1.0). Places and the page of each country, province and city lead there too, straight to the roads of that place (from 1.2.1).

---

## 🛂 Passport and stamps

<p align="center">
  <img src="docs/images/passport-en.jpg" width="170" alt="Passport">
  <img src="docs/images/passport-map-en.jpg" width="170" alt="The world map inside the passport">
  <img src="docs/images/seals-en.jpg" width="170" alt="Province seals">
  <img src="docs/images/city-stamps-en.jpg" width="170" alt="City stamps">
  <img src="docs/images/four-corners-en.jpg" width="170" alt="Four corners">
</p>

The places you've been aren't a number. They're stamps, pressed one by one into a passport you can leaf through.

- **Entry and exit stamps**: each country in its own script (日本国, 대한민국, SCHWEIZ · SUISSE), with the real date and the airport or border crossing; leaving adds an exit stamp, "stayed 9 days". Your home country doesn't stamp you: it issues the passport.
- **Your world on the first page**: the countries you've visited are coloured in and joined the way you really travelled between them. Every journey has a line of its own, out on one side and back on the other, and a ring marks where you live. (From 1.2.0)
- **The countries you've been to, on a map**: under the passport is a dark map where each country you've visited is outlined and lit, with its flag standing on it and your cities as points of light. Switch between continents, or open it full screen.
- **Province seals**: China's 34 provinces, each a cinnabar seal with its one-character name: 沪, 粤, 蜀, 黔, 滇, 秦, 陇… laid out roughly where they are.
- **City stamps**: one for every city, **with the path you walked on your first day there drawn in the middle**, so no two people's Shanghai stamp look alike. About 150 well-known cities have their own design: 北京 · 京华, 京都 · 古都, PARIS · LA VILLE LUMIÈRE.
- **Keepsakes**: crossing the equator or the date line, the Arctic Circle; where each New Year began; and **your four corners**, the farthest north, south, east and west you've been, written like an old deed, plus the highest point you've reached.
- **Sets**: visit every city in a group to earn its joint stamp: Jiangnan, the Six Ancient Capitals, the Silk Road, Yunnan, Kansai, the Swiss Alps, the American West and more, 14 in all, as carved seals, route maps or luggage labels.

**Stamping is the ceremony**, and each kind feels like the real thing:

| | Like | How it's pressed |
|---|---|---|
| Entry stamp | A customs rubber stamp | Hold, it comes down, a hard thump, the ink spreads |
| Province seal | A carved stone seal | Inked in a dish of paste, pressed, rocked side to side, lifted slowly |
| City stamp | A station date stamp | The date wheels roll to today, then a light tap |
| Keepsakes and sets | Gold foil | A line of light runs across it; a set's cities gather into its stamp |

Stamps not yet earned are **blind-embossed**: paper-coloured, in relief, every character readable but uninked.

**Four passports**: burgundy, navy, forest and midnight. Pick one the first time you open it: the cover's leather and gold or silver foil change together with the pages' paper and security print. Change it later in Settings; iCloud keeps every device the same.

---

## 🪪 Visa wallet

<p align="center">
  <img src="docs/images/visa-wallet-en.jpg" width="190" alt="Visa wallet">
  <img src="docs/images/visa-detail-en.jpg" width="190" alt="A visa">
</p>

The visas in your passport, stacked like cards in Apple Wallet, each showing how many days it has left.

- **Laid out like the real ones**: the US foil with its Issuing Post Name, Control Number and red visa number over a bridge; the Schengen sticker's VALID FOR and DURATION OF STAY; Japan's bilingual 査証 VISA; and, for Australia and New Zealand, which put no label in the passport, a grant notice. No seals, emblems or security designs are copied, and every card carries a faint Waytrace mark.
- **Point and it's read**: aim the camera at a visa page and its country, type, entries, length of stay and dates are read live, with a torch if you need it. The two machine-readable lines are corrected field by field and checked against their check digits for the number, birth date and expiry; a few agreeing frames settle it, and the name is checked against the one printed above. Or read it from a photo, or type it in.
- **Leaf through it like Wallet**: tap a card and it rises to the top while the rest settle into a pile below; tilt the phone and it leans with a slow glint of light. Its back shows the days left as a ring and the details in a grid.
- **The sums done for you**: the Schengen 90/180 rule worked out from the days you've actually been there; how many times each visa has been used and for how long; a warning when your passport has under six months left. Reminders 90, 30 and 7 days before anything runs out.
- **Visa-free destinations** (from 1.1.4): for the nationality set in Settings, every country and region the passport enters without a visa. The card is the colour of the passport cover, with the open places picked out in foil on a world map; inside they're grouped by continent and searchable, each with how many days a visit may last and any travel authorisation or online arrival card needed first. Passports of China, Taiwan, Hong Kong, Macao, the United States, Japan, Singapore and Malaysia are covered.
- Visas live only in your own iCloud; reading happens on your iPhone, and nothing from the camera or your photos is saved or uploaded.

---

## 👥 Parallel footprints

See where your footprints and a friend's overlap: **passing within the same hour**, **in the same city on the same day**, or **at the same place at different times**.

- It appears only once you've invited each other and both agreed to share; no contacts, no groups, a friend is whoever accepted your invitation link.
- The invitation link opens Waytrace's own page (waytrace.cn); one tap takes you back to the app to accept. Opened inside apps such as WeChat or Instagram, the page tells you how to continue in a browser, and the app says why when something doesn't work.
- Only a summary is shared: the rough area you were in each day (about 20 km) and the square of about 1 km you were in each hour. Nothing within 2 km of home, work or school, no place names, exact coordinates, routes or photos.
- Shared through iCloud and compared on each phone; stop at any time and the summary is deleted from iCloud.

---

## 🌟 Places for a lifetime

<p align="center">
  <img src="docs/images/must-see-en.jpg" width="190" alt="Places for a lifetime">
</p>

Two lists of Waytrace's own: **China 100** (Hong Kong, Macao and Taiwan included) and **World 100**, drawn from the World Heritage List, China's 5A scenic areas and the places travellers name most.

- **A night map**: places not yet reached are faint stars; places you've been glow warm gold.
- **A hundred small squares**: one fills for each place reached, so you can see how far you've come. The words change as you go, from "the first light is waiting for you" to "all one hundred".
- **No checking in**: stay nearby or take a photo there (imported photos count too) and it lights up on its own. A park is as big as the park.
- **Or light it yourself**: somewhere you've been that didn't light up (before you started recording, with no photo taken there) lights with "I've been here", and you can add a few photos from the trip and the date of your visit.
- **A page for each place**: tap any of them to see it at its best: a real photograph, a few lines written for Waytrace, the best time to go and how far it is, plus a flight around it from the air and a walk through Look Around. Places you've been also show your own photos from there.
- **Back to that day**: from a place you've been, one tap opens the day you first got there, with that day's route and photos.
- **Want to go**: tap ♡ to keep a place for later, and see **your nearest next stop** and how far it is.
- **Newly lit**: places reached since you last looked get a moment of their own.
- **Recognised in Places**: wherever one of these places turns up among your footprints it carries a gold "Place for a lifetime" tag and a gold edge, with its real photograph as the cover if you have none of your own. Its page opens on that photograph and its story.

The photos are freely licensed works from Wikimedia Commons, shipped inside the app so they show everywhere, mainland China included. Each page credits the photographer and licence.

---

## 🎁 Travel blind box

<p align="center">
  <img src="docs/images/blind-box-en.jpg" width="190" alt="Choose your time and mood">
  <img src="docs/images/blind-box-ticket-en.jpg" width="190" alt="The boarding pass inside">
  <img src="docs/images/blind-box-plan-en.jpg" width="190" alt="A route and things to do">
</p>

Don't know where to go? Open one. Waytrace knows where you've been, where you haven't and where you'd like to go, so the box only ever gives you somewhere **you haven't been yet**. It's on the Places tab, under Places for a Lifetime.

- **It knows what kind of day it is**: on a Saturday morning it's "You're free today. Why not go now?"; midweek it's "5 days to the weekend. Give yourself something to look forward to." When a Chinese public holiday is near (New Year, Spring Festival, Qingming, May Day, Dragon Boat, Mid-Autumn, National Day) it counts down to it and picks a fitting length for you.
- **How much time you have**: a day nearby, a weekend, a long weekend (three to five days) or a long break (about a week, further out).
- **How you want to feel**: anything, switch off, work up a sweat, old things, or city life.
- **Press and hold to open**: the box is a parcel in brown paper, tied with string, with a luggage tag that only says "?". Hold it and it shakes harder and harder, the phone shakes with it, the lid flies off and a boarding pass flips over. Three a day, and never the same place twice in a row.
- **A reason that's true**: it only says what your own footprints show, such as "You haven't lit a single must-see in Shanxi. Start here." or "You've lit 5 places, and not one is a mountain." Places on your wish list, and countries you hold a valid visa for, come up more often. Now and then it simply says: "No reason. That's what a blind box is."
- **A day nearby**: Apple Maps finds hills, water, old towns and streets near you that you haven't been to, with a time to set off (earlier if you're an early riser), the drive, and that day's weather, with a word if it'll rain. Tap Directions and Apple Maps has the route ready.
- **Longer breaks**: a route that makes sense, such as "Days 1–2 Mount Fanjing, Day 3 Fenghuang Old Town, Day 4 Zhangjiajie", each stop with its best season. Stops are only looked for in the same country or region, so nothing that needs separate papers gets slipped in. Just a suggestion; stay as long as you like.
- **Once you're there**: two ideas and **a small mission**, like "You don't need the summit. Stop wherever feels right." or "Write down the best thing you hear today."
- **Keep the boarding pass**: the place goes on your wish list. Passes never expire, and nothing nags you. They're kept in two groups, waiting for you and reached, and each can take you straight to directions.
- **When you really get there**: Waytrace knows, and stamps an arrival postmark: "73 days ago, the box gave you this place. And you really came."

No payments, nothing social. Nearby places and weather are looked up with your rough location through Apple Maps and Apple Weather, and never leave Apple.

---

## ✨ Moments that make you pause

- **Back again**: return somewhere after more than a year and you're told gently, "you were last here on 12 April 2023", the days counting up, with your first visit, last visit and today in a line.
- **On this day**: on the Today page, where you were on this date in earlier years, the photo developing like a Polaroid.
- **Travel postcards**: every finished trip makes a postcard, a photo on the front, your words on the back, the city stamp as the postmark. Share it, or **send it to yourself a year from now**: when the day comes it drops onto the screen and turns over.
- **Milestone medals**: 23 illustrated medals in bronze, silver, gold and platinum. The newest leads the page; in each kind the one you're working towards is lit and says how far is left; open a medal to see which country or city earned it.
- **Seasonal echoes**: "three years in a row in Beijing around this time", or "five months since you last went to your usual café". At most once a week, each said only once.
- **That day's sky**: every place shows that day's sunrise and sunset and that night's moon; catch a sunset there and it says "you were here at sunset, 17:08". With the day's weather from Apple Weather.

### Your story

At the bottom of Stats, a set of cards about you:

- **Traveller portrait**: from the past year, are you a night walker, a city collector or a curious explorer? The portrait is a ring of 24 rays, brighter in the hours you set out in most, with your own numbers, ready to share.
- **How far you've come**: the distance you've travelled on the ground laid along the Grand Canal, China's Highway 318, the Silk Road or Route 66, lighting up each town you pass, each with a line about it.
- **Firsts**: first time abroad, first time in each country, each city and at each place for a lifetime, year by year, each with a picture: your own photo from there when you have one, otherwise the flag or a small map. Only firsts about places: a history found in photos can't know your first flight or first night away. And the ends of your map: furthest north, south, east, west and from home.
- **Weekly recap**: a journal of your weeks. The latest week's roads lie across the map at the top, then a line for each week before it, with its roads in a small picture, its dates and distance, and the cities you went to. (Redesigned in 1.2.0)
- **Your year**: page by page like a story. The maps choose how much of the world to show, from one country to all of it; then come a turning dotted globe, a year of steps, your longest day's route, a wall of photos and **this year's passport**. It ends in a poster, every road and where you've been, each ready to share. Two pages are new in 1.2.0:
  - **Home**: every journey you made this year in the city you live in. A street you took dozens of times is dozens of fine threads side by side.
  - **My country**: for Chinese travellers, the provinces coloured in on Apple's map, bright orange for this year and pale for the years before, with how many in all; for everyone else, their country outlined with the cities they went to.

Below them is **How you live** (redesigned in 1.1.9):

- **Everyday radius and most travelled way**: drawn on a real map. The gold ring holds four days in five of this year, the dashed one last year's, and the bright line is the way you take most.
- **Cities you lived in**: where you mostly were each year, and the days spent in the cities you stayed longest.
- **Not been in a while**: places you used to go to often and haven't lately, with a photo you took there and how long it has been.

<p align="center">
  <img src="docs/images/year-en.jpg" width="190" alt="Your year">
  <img src="docs/images/year-home-en.jpg" width="190" alt="Home">
  <img src="docs/images/year-country-en.jpg" width="190" alt="My country">
  <img src="docs/images/globe-en.jpg" width="190" alt="Distance">
  <br>
  <img src="docs/images/story-en.jpg" width="190" alt="Your story">
  <img src="docs/images/weeks-en.jpg" width="190" alt="Weekly recap">
  <img src="docs/images/milestones-en.jpg" width="190" alt="Milestones">
  <img src="docs/images/stamp-ceremony.jpg" width="190" alt="Set complete">
</p>

---

## 🧩 Home Screen widgets

From 1.1.0 there are three, updated when Waytrace is opened:

- **Footprints** (small): the Earth at night turned to where you've been, beside your countries and cities.
- **Footprint Map** (medium and large): the countries you've visited lit, with a light on every place; touch and hold to switch it to China or to just where you've been. The large one adds how much you've explored and how far you've travelled.
- **Today's Footprints** (small and medium): how far you went today and where you are, with the route drawn as a line of light. The medium one adds your steps and how many places you went to.

The Lock Screen has two as well: **Today's Footprints** (today's distance, steps and where you are) and **Footprints** (your countries and cities, with a ring for how much of the world you've explored). Tapping a Today widget opens Today; Footprints and the map open the Footprints page.

<p align="center">
  <img src="docs/images/widgets-en.webp" width="640" alt="The Footprint Map, Today's Footprints and Footprints widgets, with the Lock Screen widgets">
</p>

---

## ⌚ Apple Watch

- Opens to a map: where you are, today's route, the place you're at.
- Record hikes, runs and rides without your phone; start one on iPhone and the watch joins in.
- Complications: how far you've gone today and where you are.

---

## Changelog

What each version added, changed and fixed is in the [changelog](CHANGELOG_en.md), newest first.

## If something goes wrong

- **It closes as soon as it opens**: 1.0.2 did this on early iOS 27.2 betas; 1.0.3 fixes it. Update to 1.0.3 or later from the App Store.
- **Any other crash or freeze**: send us the log from Settings › Export Diagnostics Log. From 1.0.3 on, the log notes why the app last closed unexpectedly.
- **You can't get into the app**: on the iPhone open Settings › Privacy & Security › Analytics & Improvements › Analytics Data, find the most recent file whose name starts with `RecordPath-`, and share it with us.
- Or open an [issue](../../issues) here.

## Privacy

Waytrace **has no server of its own**. Your routes, places, trips and photos live only on your devices and in your own iCloud; the developer can't see them. Place names come from Apple's map service, and photos are only read on the phone. See [PRIVACY.md](PRIVACY.md).

## Under the hood

| | |
|---|---|
| Interface | SwiftUI, MapKit, Swift Charts, iOS 26 Liquid Glass; every stamp is drawn live with `Canvas` and `Shape`, with no image assets |
| Storage and sync | SwiftData with a CloudKit private database; stamps are worked out from stays rather than stored; seen-stamp state and postcards sync through iCloud key-value storage |
| Background location | `CLLocationUpdate.liveUpdates` + `CLBackgroundActivitySession`; a `CLMonitor` geofence during long stays, with significant-change as a backstop |
| Places | `MKReverseGeocodingRequest`, `MKLocalPointsOfInterestRequest`; WGS-84 → GCJ-02 for maps in China |
| Every road | Each track simplified ahead of time at street, city and country detail, cached locally and read incrementally; drawn in layers of `MKMultiPolyline`, so overlaps brighten on their own |
| Visa reading | VisionKit `DataScannerViewController` live, Vision for photos; ICAO 9303 machine lines corrected per field and verified by check digit, with multi-frame voting; Core Motion drives the cards' sheen |
| Parallel footprints | CloudKit zone sharing (`CKShare`), summaries uploaded by day only when they change |
| Motion and health | CoreMotion for how you travel, HealthKit for steps; workouts and their routes come in from HealthKit as tracks |
| Apple Watch | watchOS SwiftUI app, WidgetKit complications, `HKWorkoutSession`, WatchConnectivity |
| Live Activities | ActivityKit: Lock Screen, Dynamic Island, watch Smart Stack |
| Languages | String Catalog, Simplified Chinese and English, switchable in the app; stamps print the place's own script, names around them follow the app's language |

Track points are compressed (LZFSE) into `TrackChunk`s, a few dozen CloudKit records a day. Countries, cities, stamps, milestones and trip finding are computed on a background thread; with 6,000 places and a passport of over a thousand pages, pages are still built only as they're turned. No third-party dependencies.

<details>
<summary>Project layout</summary>

```
RecordPath/
├── App/            Entry point, tabs
├── Persistence/    SwiftData models, track encoding, iCloud sync
├── Location/       Background location engine, travel mode
├── Places/         Place naming, frequent places
├── Health/         Steps, workout route import
├── Account/        Sign in with Apple
├── Features/
│   ├── Today/          Today, timeline, on this day
│   ├── World/          Places, country pages, continent filter
│   ├── Stamps/         Passport, passport styles, stamp drawing, landing motion, keepsakes
│   ├── Visas/          Visa wallet, visa cards, live scanning
│   ├── Trips/          Trips, postcards
│   ├── Celebration/    Stamping ceremonies, back again, milestones
│   ├── Stats/          Stats, your year
│   ├── Onboarding/     Onboarding, places from Photos
│   └── Settings/
├── Watch/          Sync with the watch
└── Shared/         Stamp book and catalog, maps, photo import, trip finding, GPX
Common/             Code shared by iPhone, watch and complications
WaytraceWatch/      Apple Watch app
WaytraceWidgets/    Complications
WaytraceLiveActivity/  Live Activities
```
</details>

## Running it

- Xcode 26 or later; iOS 26+ (iPhone), watchOS 26+.
- Open `RecordPath.xcodeproj` and run the RecordPath scheme. There's nothing to install.
- To run on a device, change the Team under Signing to your own.
- Debug builds have Settings › Developer for demo data and ceremony previews, and launch arguments too:

```bash
# Unit tests
xcodebuild test -project RecordPath.xcodeproj -scheme RecordPath \
  -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:RecordPathTests

# Load demo data plus 6,000 photo places on launch (empty store only)
xcrun simctl launch booted com.honywen.waytrace -stressData

# Preview one kind of ceremony: province / city / country / special / set / reunion / postcard
xcrun simctl launch booted com.honywen.waytrace -ceremonySamples province

# Simulate a walk in the simulator
xcrun simctl location booted start --speed=12 31.2245,121.4466 31.2310,121.4650 31.2400,121.4900
```

Design decisions and field testing for each round are in [PRODUCT_REVIEW.md](PRODUCT_REVIEW.md); the pre-launch list is in [LAUNCH_CHECKLIST.md](LAUNCH_CHECKLIST.md).

## License

Licensed under **[PolyForm Noncommercial 1.0.0](LICENSE)**.

- ✅ Personal study, research, own use and modification, and use by nonprofits and educational institutions: yes.
- ❌ Any commercial use (including paid or ad-supported apps, or use in a company's products or services): no.
- For a commercial license, contact the author on GitHub.

Copyright © 2026 lxyeternal
