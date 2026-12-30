# Changelog

What changed in each version of Waytrace: what's new, what was adjusted and what was fixed. Newest first.

[简体中文](CHANGELOG.md) · [Back to the README](README_en.md)

---

## 1.2.1 · 2026-12-30

**New**

- Settings has a Home page that takes several: where you live, your hometown, your parents' place, or any name you give one, which you can change later. Tap one of the places you've slept, or search for an address, neighborhood or city and drag the map to the exact spot. It can be somewhere you haven't been since you got the app: your first visit there is filed as home. ([#18](https://github.com/lxyeternal/PathTracker/issues/18))
- Going back to any of your homes is no longer a trip, and you're no longer asked to save it as one; neither is a city where you change trains on the way from one home to another. Going somewhere from your hometown still is.
- Trips you kept that were only going home are listed on the Home page, to be removed one by one or all together. Your tracks and places stay.
- When Today says it looks like you're in some city, you can tell it that you're home.
- A day with nothing recorded can have a route added too: go to that day in Today, or tap it twice in the calendar, and Add a Route is there below.
- Every Road is now on Places, and on the page of each country, province and city: it opens on the roads you took there, to be narrowed to one visit, a year or any stretch of time. The roads of some city at some time no longer have to be looked for in Stats.
- Provinces & Cities: switch Places to China and tap the line that says how much of it you've explored, and you'll see which cities of each province you've been to and which you haven't. Tap one you haven't to add a visit from before you had the app. A province's page lists what's left of it too.
- Search on Places finds provinces and cities.

**Changed**

- Choosing Home as the type under Edit on a place makes it one of your homes too, under any name you write.
- Your firsts no longer include cities where you have a home, and Parallel Footprints never shares anything within 2 km of a home set in Settings.
- The app opens faster, and the pause just after opening is shorter. Trip and workout cards, small maps, photos and the figures on Places and Stats start with what you saw last time and update if anything has changed, instead of filling in from blank or from zero. The more places you have, the more you'll notice it.
- New routes are more accurate: fixes that stray while GPS is still waking up, or leap aside and back, are left out; GPS wandering while you stay put no longer counts as walking; lines that tremble between tall buildings are steadier; and on a mountain path the tips of the hairpin bends are kept, so far less of the distance goes missing. The same goes for the route and distance while you're recording. What you recorded before stays as it is.
- Setting off is noticed sooner with all-day recording on: soon after your phone feels you walking or riding, so the straight line at the start of a journey is much shorter.
- The launch screen is dark, like the app.
- How much of China you've explored is counted out of 391 cities, and every place you've been belongs to one of them: Kunshan counts as Suzhou, and the counties and cities a province runs directly, like Wanning in Hainan or Shihezi in Xinjiang, are included (it was 361, without them). The widgets count the same way.

**Fixed**

- A few explanations still pointed to where things used to be: where to start recording, and where a recording is kept. They now say where they are.
- Adding a route to a day without one no longer makes that day's distance smaller: if your phone counted more on foot, that's what is shown.
- A station or airport that couldn't be looked up without a network is no longer taken as not being there: once you're online, whether it was a train or a flight is worked out again.
- Places synced from another device show up on Places as they arrive, not the next time you open the app.
- Towns of Beijing, Shanghai, Tianjin and Chongqing are no longer taken for cities of their own.
- Some places in China were only known by their province, such as Sichuan. They now belong to the city they're in, and count in your city cards, city totals and stamps.
- Two cities side by side, such as Guangzhou and Foshan, are no longer taken for one.
- Deleting all data in Settings also deletes the small map pictures kept on your phone.

## 1.2.0 · 2026-12-25

**New**

- Your year in footprints has two more pages, each with a card to share. Home draws every journey you made this year in the city you live in: a street you took dozens of times is dozens of fine threads side by side. My Country colours China's provinces in their own outlines on Apple's map: bright orange for this year, pale for the years before, only an outline where you haven't been, with how many in all and how many this year. For other nationalities it outlines the country and marks the cities you went to. It's left out in a year you didn't go back.
- The full list of sights, under All on the Footprints page, can be narrowed to the hundred places worth a lifetime or to one country, with the number in each. It works together with search.
- Playing back a route, the dot on the map is now a figure in three dimensions: someone walking or running, a cyclist pedalling, a car with its lights on, a metro or train of several cars, a boat or a plane. It turns the way the road turns, and the cars of a train follow one another round the bend. Steps and wheels keep to the distance covered, and the figure changes as your way of travelling does.

**Changed**

- The maps of your year in footprints choose how much of the world to show: China with only the provinces you went to lit for a year spent there, the region for countries close together, the whole world when they lie far apart. Every country has its flag, every city a light and every province a white point on its capital, matching the numbers beside them.
- The cards for the year, the roads travelled and the places visited are redrawn. The roads now include flights and long ways between cities, with the streets you covered in several countries each on a tile of their own; the places have a line for each country, and city names no longer break across lines.
- The list of weekly recaps is redesigned as a journal: the latest week's roads across a map at the top, then a line for every other week with its roads in a small picture, its dates and distance, and the cities you went to or the places you don't go to every week.
- During playback the route is drawn as amber light behind the figure. The map moves in to the first street before it sets off, then follows smoothly, higher for long stretches and lower for short ones. A long flight no longer takes most of the time, and short stretches stay long enough to be seen. At the end the map climbs smoothly back to the whole route. You can drag the map at any time; pause and play again, and it goes back to following. The hybrid and satellite maps are flat during playback, without the signs of shops.
- Adding a missing route now shows the day's recorded tracks and places faintly on the map, so you can see where the record breaks off. The start and the end are two pins: tap the map to put one down, or drag it.
- A pin near a recorded track or place settles on it and fills in the time you were there; times you set by hand are left alone.

**Fixed**

- The maps of your year in footprints marked only the few countries close together, not matching the number of countries and cities.
- A walk round the block and back to where it began shrank to a dot on the map and stood still during playback; the whole loop is drawn now.
- During playback the map showed patches of bare grey as it moved further off or nearer. What it is about to pass is now prepared beforehand.
- Some places had their country's name for a city ("Thailand"), counted as one city more.
- The world map in the passport and the year's passport joins countries the way you really travelled between them; every line used to start from the country of your nationality. The ring marks where you actually live, and your nationality stays as it is.
- Every journey on the passport map has a line of its own instead of lying on top of another: out on one side, back on the other, and a little further out each time you go again; lines from one place fan out at angles of their own.
- The lines on the Footprints globe also follow the ways you travelled between cities instead of all fanning out from home.
- Antarctica no longer lies under the flags on the passport map.
- New stamps you hadn't looked at yet are no longer missing from the shared picture of the year's passport.

## 1.1.9 · 2026-12-22

**New**

- A visit's times can be changed: tap Edit on a place's page to set when you arrived and left. The times stop at the places and routes before and after it, so they don't end up out of order. Where you still are, the arrival can be changed.
- One time at a place recorded as two visits can be merged: tap "Merge with…" in Edit, and the times become one stretch with the notes and photos of both. It's offered only when both are the same place and you didn't go far in between.
- Backup and restore: tap Back Up Everything in Settings › Manage Data to save your tracks, visits, trips, photos, visas, passport style and places to go in one file, to keep in Files, AirDrop or send to yourself. On a new phone, tap Restore from Backup or open the file from Files. Only missing records are added, what you have stays as it is, and restoring twice doesn't double anything.

**Changed**

- A short route drawn by a drifting fix during a visit no longer shows on the timeline by itself if it never got 300 m from the place. The track is kept.
- Pages stay smooth with years of records and photos: words and figures come first, maps and photos follow, and what has been worked out is kept for next time. Trips, Stats, the year report, milestones and route replay gain the most.
- "How you live" on the Stats page is redesigned: your everyday radius and most travelled way are drawn on a real map, the cities you lived in and stayed longest in share one card, and places you haven't been to in a while come with a photo and how long it has been.

**Fixed**

- After visiting Footprints or Trips, several pages kept redrawing in the background and slowed the whole app.
- With two home bases of equally many days, the trips found and "farthest from home" could change each time the app was opened.
- Delete All Data on the data page did nothing when tapped, and the result of tidying tracks never showed.

## 1.1.8 · 2026-12-21

**Changed**

- Add a Route finds where recording broke off by itself: besides between two places, it now appears where a route stops well short of the next place, where the first stretch after leaving starts hundreds of metres away, and where one journey loses a stretch in the middle. The start, end and times come from either side of the break, and the way of travel follows the routes on either side. The plus beside the Timeline heading opens the day's latest break.
- An added route joins the routes before and after it when they're the same way of travel: a walk that broke off in the middle reads as one walk once filled, with its distance and time added together, and only the added stretch is dashed on the map. Different ways of travel stay apart.
- A break you don't want to fill can be let be: touch and hold "Add a Route" and choose "No Need", and it isn't offered again. A short dotted line stays in its place; touch and hold it and choose "Offer to Add a Route Again" to bring it back.
- When the day before ended at one place and the next day's first record is hundreds of metres away, the next day opens with Add a Route too.
- When an added route has walking on both sides but a pace far too fast for walking, and both ends are by stations, it starts out as the subway.
- When location drops out while recording and comes back 400 m on (it was 1 km), the stretch is filled in from the phone's motion history by itself, so fewer breaks are left to fill by hand.

**Fixed**

- When location only woke on the way out, so one place's departure and the next place's arrival were the same moment, an added route no longer lands after the next place. It now sets off as long before the arrival as the way takes, the earlier stay ends then, and the route sits between the two places.
- Deleting an added route puts back the times it had moved on the places before and after it, so no stay is left short.
- A break you let be no longer comes back after reopening the app, or after the route beside it is split or given another way of travel.
- The Today page uses less battery and scrolls more smoothly: the day's timeline is worked out once and each track's ends are read once, instead of the whole day being worked out several times with every location fix while recording.

## 1.1.7 · 2026-12-16

**New**

- Add a Route: put in a stretch that wasn't recorded. Where two places on the timeline have no route between them, "Add a Route" appears with the start, end and times filled in from those places; the plus beside the Timeline heading starts one from scratch. Set an end by tapping the map, picking a place from that day or searching. Walking, cycling and driving follow the roads; other ways, or when no route is found, are a straight line. You're told when the times don't fit the way of travel, or when something was already recorded then. Added routes are dashed on the map and count toward the day's and the trip's distance, but not toward Every Road.
- Lock Screen widgets: Today's Footprints shows today's distance, steps and where you are; Footprints shows your countries and cities, with a ring for how much of the world you've explored.

**Changed**

- The medium Today's Footprints widget adds your steps and how many places you went to; the medium Footprint Map adds how much you've explored.
- Tapping a widget opens the page it's about: Today's widgets open Today, and Footprints and the map open the Footprints page.
- Country pages: the flag sits beside the country's name instead of on a line of its own, and the map opens on the whole country, China included, rather than just the cities you went to.
- Country names are the same everywhere: China is "China" (no longer "China mainland"), Taiwan is "Taiwan, China", and Hong Kong and Macao are as before, on country pages, place details, the passport, visa-free lists, stories and the calendar.

## 1.1.6 · 2026-12-15

**Changed**

- The Today page's top is laid out anew: the date sits in the middle, with only the calendar and your profile on the right; replay moves to the map's lower right corner; and beside the distance, past a fine line, are your steps and visits. Starting a recording is still on the recording card below and under the plus on the Trips page.
- Photos at a place on the timeline are back to a row of small squares: swipe sideways to see them all without opening each one. Each day's photos on a trip's page are back to a sideways row too, lined up with the day's timeline.
- On a trip's page, each place in a day now has something on its right: how long you stayed, “Overnight” for a night at a hotel or at home, or, for places on the Worth a Lifetime lists such as Kiyomizu-dera or the Shibuya Crossing, the gold tag, once per entry on a trip (the Temples of Kyoto are tagged on the first temple only).
- Chinese and Japanese city names drop a trailing 市 everywhere, so a trip no longer reads 上海市 → 成田市 → 东京.
- The “N photos” button at the foot of a trip's page is gone, since each day's photos sit under that day; Add Photos stays.

**Fixed**

- When a journey reaches home or a hotel after midnight, the day it set off on now ends at that place, and the next day starts from it, so the two days join up.
- A long way out over the sea, such as a speedboat back from the Similan Islands, is no longer saved as a drive. Over waters like a marine park Apple's map sometimes doesn't say it's sea, and such legs were missed; now one far enough from shore, at a boat's speed, where the map names no street, counts as a boat ride. The last two weeks are looked through again.
- After a trip ended, the “Looks like you're in…, Start Trip” and “You're home, End Trip” cards no longer take turns appearing, and no longer create the same trip over and over. Places a trip already holds aren't offered again, and once you're back home the card reads “You went to…” and saves the whole outing as a finished trip in one tap. Any duplicate trips left from before can be deleted from the trip's page.

## 1.1.5 · 2026-12-14

**Added**

- A new way of travelling: Boat. Ferries and boat trips out to an island used to be filed as drives. Now, when a ride goes out over the sea or a lake, the stretch on the water is recognised and saved as a boat ride, while the drive to the pier stays a drive. The last two weeks are looked through once too. If it gets one wrong, Boat is in the list of ways to set by hand.
- “Split in Two” is now “Split Route”: the route is drawn on a map, and tapping anywhere along it, or sliding the bar below, shows the time at that point and how far it is from the start; “Split Here” cuts it there. A route can be split into two, three or more parts, each with its own way of travelling, and the map colours each part by it. To undo a cut, go back to that point and tap “Join Here”.
- The Today page's map follows the timeline: as you scroll, it stays at the top and lights up the place or stretch you're reading, dimming the rest of the route.
- On past days, and on today after 9 pm, the timeline ends with a line about the day, such as “That day you went to 5 places and spent 12 hr out”.
- Lights on the Footprints globe grow brighter and a little larger the more you've been there: a place seen once is a faint point, and home and the places you live glow strongest. The first time a city appears on the globe, a thin gold ring spreads out from it, once.
- Tap a city's light on the Footprints globe and the globe turns to it, with a card showing the city and country, how many days you stayed and your first visit; tap the card to open the city.
- Look back by year under the globe: drag through the years to watch your places light up, with the countries, cities, sights and days below following along.
- Tapping an entry stamp, a province seal or a city stamp in the passport now opens that day: the stamp, the date of your first visit, a photo from the day and the route you took, with a way to see the whole day or open the city, province or country.
- The passport has three ribbon bookmarks (Recent, Year and Country) that turn straight to their page, and it opens where you last left it.
- In the calendar opened from the Today page, the days of a trip are joined by a thin gold band, and the day you first reached a city or country carries a tiny stamp. Tap a day to see where you went and how far, plus the trip's name if it was part of one; tap again to open that day.
- A “How you live” section on the Stats page: your everyday radius this year against last year, the cities where you spent the most days, your most travelled route, places you haven't been to in a while, and how your main city and everyday routes changed year by year. Each card appears only when there's enough data.

**Changed**

- A place's “Post” section is now “Notes”, “Post Photos and Thoughts” is now “Capture This Moment”, and you finish with “Save” (a check mark) instead of “Post” and a paper plane. These photos and words stay with you; the old wording made it sound as if they would be shared.
- The Weekly Recap card on the Stats page now spans the whole row: how far you went last week and how many places on the left, the week's seven days as bars on the right, with the busiest day lit.
- A place's photos are laid out by how many there are: one shown large, two or three in a staggered row, more as a small pile with +N.
- The timeline says where each place came from: places found in your photos show “Taken at 14:32”, and places added by hand show “Added by hand”.
- At most one card sits above the timeline: besides the recording status, one of a trip suggestion, On This Day or an echo.
- Closing a stamp ceremony part-way now counts only the ones you saw. The rest wait in your passport, marked by a small gold dot on its card on the Footprints page, and play when you tap Watch there instead of popping up on every launch. A new country is no longer pushed out of the queue by a run of new cities.
- A trip's page now reads like an album told day by day. The cover shows the trip's map, name, cities and dates, with days, cities and distance in one line below. Then come DAY 01, DAY 02 and so on, each with that day's cities, its places in order and its photos; tap a day to open it on Today. Notes and the travel postcard come at the end. Workouts keep their layout.
- One visual language across the app: amber gold is the brand colour, blue is only for system controls, green means recording, orange means paused or needs attention, and red means delete. Cards use two corner sizes, big figures and their units share one size ratio, everyday motion is quicker and celebrations are gentler, and glass is kept for floating buttons and bars.
- The passport feels more like the real thing: a fine leather grain on the cover, foil with a soft sheen that follows the phone's tilt (still when Reduce Motion is on), fine engraved security lines on the pages, stamps whose ink and edges differ from one to the next, and a soft shadow along the fold as a page turns.
- Search on the Footprints page is now a magnifying-glass button at the top right; pulling the page down only opens the globe. The titles of the Footprints, Trips and Stats pages have moved up into the top bar, on the same line as the buttons at the right, instead of taking a line of their own.
- Titles on inner pages: on the picture-led pages (a country, province, city, trip or place) and on pages such as Firsts and a journey route, the name fades into the top bar once the large title on the page has scrolled away, so you always know where you are; a journey route no longer shows its name twice at the top. When a map or photo scrolls up under the top bar, the bar turns solid black so the title never sits on top of the map.
- Titles on sheets: on Settings, Start Recording, New Trip, Edit Trip, the post composer, Split Route, the visa editor, postcards and other sheets, the top bar takes the sheet's own colour once you scroll, so nothing shows through behind the title. The close button on a route's details has moved from the top right to the top left, like every other sheet; scrolled down, a route's details show a title such as “Walk · 1.3 km” in the top bar, and a place's details show the place's name once it has scrolled away.
- Buttons follow one style: a page's main button is solid amber with dark words (“See This Day” on a stamp's page no longer turns red or blue with the stamp, and “Send to Yourself in a Year” on a postcard and “Get Directions” on a boarding pass match it), the quieter button beside it is a pale capsule, and glass is kept for controls floating over a map, a photo or the camera. Full-width buttons share one height. The Travel Postcard card on a trip has a shorter line that no longer wraps onto three lines.
- Text follows one hierarchy: the section titles on Footprints (Cities, Frequent Places, Sights and the rest) are bold like every other page, and “This Route” in a move's sheet is a small grey section title like “Notes” and “The Sky That Day” in a place's sheet. The Life Radius line on Stats breaks after the year instead of leaving one word on its own.
- A cleaner visa wallet: details already printed on the visa aren't listed again; validity is a timeline from issue to expiry marking today and each entry; under “Used for” each trip is listed with its cities, dates and days and opens that trip or day; Edit, Copy Number and Delete are in the ⋯ menu at the top right.
- The selected tab, text links and buttons such as Back to Today are amber gold too, with dark text on the buttons so they read clearly.

**Fixed**

- The app could close unexpectedly when the Today page picked a new echo card.
- On a day's full-screen map, a location-arrow button sat in the status bar's corner next to the battery, and did nothing when looking at an earlier day. It now shows only when today is being recorded and the map shows where you are, and sits below the buttons at the top, like the compass. The route is also framed between the top buttons and the summary at the bottom, no longer under the summary.
- With nationality left on “Automatic (where you've spent the most time)” and no passport in the visa folder, the visa folder showed no visa-free destinations. On automatic it now uses the country you've spent the most time in, so if you're mostly in China it shows where a Chinese passport goes without a visa.
- A journey that set off late in the evening and arrived after midnight was counted on the next day, so a new day opened with last night's walk. A journey now belongs to the day it set off, shown whole, with its route and distance; a night at home or in a hotel still shows on both days, so the morning shows where you set off from.
- In battery saver mode, the last location of the evening and the first of the morning were joined into a journey through the night. Locations more than half an hour apart are no longer joined.

## 1.1.4 · 2026-12-11

**Added**

- The Visa Wallet has Visa-Free Destinations: for the nationality chosen in Settings, every country and region the passport enters without a visa. The card is the colour of your passport cover, with a world map on it and the open places picked out in foil. Inside, they are grouped by continent and searchable, each with how many days a visit may last; where a travel authorisation (such as ESTA or the UK ETA) or an online arrival card (such as MDAC or TDAC) is needed first, it says so under the name. Passports of China, Taiwan, Hong Kong, Macao, the United States, Japan, Singapore and Malaysia are covered, and the list follows a change of nationality.

**Changed**

- Speeds read as km/h in every language (Chinese used to spell out “公里/时”), so figures side by side no longer crowd each other.
- A day opened from Trips, Places or Stats now has a Back to Trips (or Back to Places, Back to Stats) button at the bottom that returns to the page you came from; the previous and next day arrows work as before.
- Places You've Been on a city's page is listed in full, with nothing folded away, and a place visited once opens straight on that visit.
- When you fly to another country during a trip, Today asks whether to close that trip here and start a new one from landing; back home, it asks whether to end the trip, with the way back counted in. Nothing ends until you tap.

**Fixed**

- A GPS fix that jumped a few hundred metres in an instant during a walk could be saved as a “flight” of a few hundred metres at tens of thousands of km/h. Nothing under 20 km counts as a flight now: such a jump joins the walk or ride around it, and ones already saved as flights are put right when the app opens, unless you set the way of travelling yourself.
- Opening a city in Places sometimes listed Places You've Been as a single row with the city's own name (say, Chengdu), followed by a large gap, with the places only one level further in. Each place now has its own row. Spots found in photos, known at first only by their city, are looked up street by street and shop by shop as the city's page is opened; until then they are lit on the map rather than listed as the city again.
- Start Trip, tapped while away, now begins the trip when you arrived in that city, not with the same day's route through the country or city before.
- For some places Apple gives only the local-script name (around Phuket's airport, "อ.ถลาง"), so places and trip names showed up in Thai. Near a well-known city its name in your language is used instead ("Phuket"), and places already recorded and trips named after them are renamed too.

## 1.1.3 · 2026-12-10

**Added**

- A sight's page now opens on a photograph of it: yours if you took one there, otherwise a freely licensed photo from Wikipedia, credited to its author. A button in the corner switches back to the map. Opened from Footprints, the photos you took there are listed below. On a stay with nothing posted yet, the photos from that visit sit right in Post, with the post button beneath them, instead of in a section of their own. A sight inside a must-see city (Kiyomizu-dera in Kyoto, say) shows its own photo and name rather than the city's cover, and so do sight cards. Places inside your privacy zones are never looked up online.
- Weekly Recap: tapping Monday's Last Week notification opens that week, with its routes on a map, how far you went each day, how you got around, where you went and how it compares with the week before. Every past week is in Stats › Your story, with nothing to file away.
- The timeline keeps the moments that stood out, and they catch the eye: the stop's dot on the line wears a ring of warm light, with a warm badge beneath it. Back somewhere after more than a year, the badge reads "Back after 2 years · visit 2", and tapping it plays the reunion again. A first country, city or must-see place is noted under its stop too.
- The reunion page has a Write a Note button for a few words and photos about the stop, which then show on the timeline.
- Snap a metro ride to its line, in Singapore and Shanghai: underground there's no location, so a ride used to be a straight line across the city. Open the ride, choose Snap to Metro Line, check where you boarded and got off, and the track follows the real line, changes included. When one ride was recorded as several pieces, with stops at stations that weren't visits, snap the first piece and pick the station you really got off at: the later pieces and those stops merge into one ride. Restore Recorded Route puts it back at any time, every piece and stop included. Line data comes from OpenStreetMap.
- A new Shortcuts action, Export Daily Timeline, saves a day's stays and travel times as a JSON file to a folder you choose, and can run as a daily automation. Coordinates, addresses and place names are left out by default, and privacy zones are never exported.

**Changed**

- Route replay moves in close and follows the moving dot: near enough to tell the streets apart on foot, higher up for a bike ride or a drive, so tangled stretches are easy to follow. When the replay ends, the camera pulls back to the whole day.

**Fixed**

- Taiwan shows China's flag, labelled Taiwan; Hong Kong and Macao keep their own flags. Where flags stand in a row with no names, mainland China and Taiwan share one. With the device region set to mainland China, Taiwan no longer shows as a crossed-out box.
- Tapping the Last Week notification opens that week instead of leaving the app where it was.
- The map on Stats › Every Road no longer sits zoomed far out: for a week, month or year the routes fill the card instead of huddling small in the middle. The full-screen map does the same for Today, Week and Month, and when those days were spent in places far apart, such as Shanghai and Singapore, it opens on the one with the most routes.
- When two stretches of travel begin at the same moment (a filled-in gap and a recorded ride both counted from leaving home), the timeline no longer shows one of them twice and leaves the other out.
- A flight is no longer broken into "cycling, flying, cycling, flying": the phone often takes the climb, turbulence and taxiing for a bicycle or a car, and these stretches now count as the flight unless there is a walk between them. A stretch at hundreds of km/h is no longer recorded as cycling.
- You can't get out of a car and onto a bicycle without walking a few steps, so a drive and a ride with no walk between them now become one stretch, travelled the way it mostly went. A journey that ended at a place reached after a gap in the signal is now joined up this way too. The past week's records are tidied once automatically.

## 1.1.2 · 2026-12-07

**Added**

- A stretch of travel can be split in two: pick a time and give each part its own way of travelling, such as a drive and then a bike ride. No more deleting it to start over.
- A new way of travelling, Train: high-speed and other trains are no longer taken for flights.

**Changed**

- The way you travelled is worked out over the whole journey: a subway stopping at stations, a bike at red lights and a car in a jam stay one ride, with no stray walks cut out of them. Without Motion & Fitness access, a "walk" under 2 minutes and 150 m between two stretches of one ride counts as the ride. Getting off or changing counts only when the phone counted steps. When it can't tell, the parts stay apart.
- A lost signal no longer means subway by itself: it's a subway only when both ends are near a station, and otherwise a ride.
- Sights count only when you walked there: passing one on the subway, a bus or in a car no longer checks it in. An ordinary sight has to be within 50 m (it was up to 500 m); a park, a lake or an old town reaches 300 m, but only after a walk around it, and a poor location fix doesn't count.
- A train has to start or end at a railway station and hold 120 km/h or more for several minutes. A car doing 120 on a motorway is no longer called a train. Above 162 km/h no car keeps up, so that is still a train wherever it began.
- A flight has to run from one airport to another. When there are no fixes at all over 150 km or more, the way is drawn as a flight only with an airport at both ends; otherwise it is a train or a ride by its speed, not a flight every time. Recorded stretches at plane speed with no airport at both ends, and slower than 450 km/h (a maglev), are a train.
- Before deleting a stretch, the app says the location data goes with it for good, and that you can change the way of travelling or split it instead.

- On Today, the pause button beside "Recording" and the auto-resume button on the paused card are larger and easier to hit.
- On Today, the record button at the top right no longer repeats when the "Start recording" card below already shows it.
- The distance over Today's map no longer has a shadow behind it.
- On the full-screen map, the distance in the bottom bar no longer breaks over several lines; when the travel icons don't fit, fewer are shown and the figures stay whole.
- With Reduce Motion on, the recording dot and the "Now" ring on the timeline no longer pulse.

**Fixed**

- Leaving a place after a long stay no longer draws one straight line from the door to hundreds of metres or kilometres away: while you stay, the app keeps running on coarse location that costs next to nothing, asks the phone each minute whether you have started walking or riding, and turns GPS back on as soon as you set off. Before, it waited for the system to say you had left, which often came late.
- Losing the signal on the subway no longer counts as stopping there, so it no longer brings a "new sight" notification.

## 1.1.1 · 2026-12-05

**Added**

- A trip's “…” menu can merge it with a trip a few days before or after: it keeps this trip's name, joins the dates and keeps the photos and notes of both.
- The last page of the Year in Review lets you choose what to share: the year poster, this year's passport (the footprint map and visa page, as in the app's passport), your roads drawn on a map, and the places you went. Pick several to share them together.
- Sharing works the same way everywhere: one page shows the picture first, then Share. Trip postcards, milestones, province seals, the Traveller Portrait and route cards all use it.
- The globe on Places turns with a sideways swipe without opening it, and spins on a little after you let go. Switching to China turns it to face China, and switching back to World turns it back. A tap or a pull down still opens it full screen.
- The link `waytrace://year` opens this year's Year in Review, so the Year in Footprints event on the App Store leads straight to it.

**Changed**

- Trips found from photos stay one trip when a few days in the same city have no photos, instead of splitting in two (a week in Yinchuan with two days without photos, say).
- The Every Road card in Stats has a lighter fade at the top and shows only the distance under its title, without repeating the days.
- The fade at the bottom of the map on Today is softer, and the figures under it are clearer.
- On Places, a row of round flags sits under the figures: the countries you stayed in longest first, and a last circle saying how many more there are that opens the full list. Switched to China, the row shows the provinces you have been to instead, each a small round seal with its one-character name, such as 沪 or 蜀, that opens the province, and the last circle opens the provinces page of Passport & Stamps. How much you've explored is now a row of fine gold ticks.
- The figures on Places use the same bold rounded type as the rest of the app instead of a thin one.
- Passport & Stamps takes two lines: entries on the first, provinces and cities on the second, so the last number no longer drops to a line of its own.
- The Visa Wallet card shows where your visas still in date are for: a few small round flags laid over one another, “+” how many more, and how many are valid under them. A Schengen visa shows the EU flag, and a visa running out is named on two lines when one is too short beside the flags.
- On the City cards, the small yellow dot that marked the city is now a lamp: a bright bead inside a thin ring of light with a soft glow.
- Frequent Places on Places now match the city cards above: the map fills the card, with the name, visits and time across the bottom. Places and sights with no photo show their mark, in its colour and where the map will put it, before the map loads, instead of an empty block.
- The filters above Sights are a line of words, the chosen one in bold with a gold line under it.
- The cards under Your Story in Stats are no longer only words:
  - the Firsts ticket shows that first's picture on its right (a must-see's own photo, otherwise your photo from that day, the flag or a small map);
  - How far your distance would take you has a small painting of the road beside its title, the stretch you've walked lit;
  - Parallel Footprints draws its two roads across the whole tile;
  - Milestones shows your last three medals side by side.
- The World / China switch on Places follows your nationality: China appears only for people from mainland China, Hong Kong, Macao or Taiwan, and everyone else sees the world alone. With no nationality set, the country you've spent most time in decides.
- The Provinces page in Passport & Stamps follows nationality too: people from elsewhere get Passport, Cities and Keepsakes.
- Must-See follows nationality too: people from elsewhere see the World 100 alone.
- Nationality moved from the profile to Settings, just above Passport Style. The first time the passport opens, it's picked along with the cover, and that card folds away once chosen.

**Fixed**

- Sharing the Traveller Portrait showed blank document icons in place of the moon, sun and centre symbol; the shared picture now carries the Waytrace name.
- Sixteen Places for a Lifetime had a wrong or unrecognisable photo and now show their own, with the credits to match: West Lake, Crescent Lake and Hawaiʻi showed a lake in India, a lake in the United States and the Italian coast; Ejina's poplars, Qinghai Lake, the Jungfrau and Table Mountain didn't show the place itself; Wutai Shan, Sanqingshan, Gulangyu, Putuoshan, Yamdrok, Sun Moon Lake, the Grand Palace, Victoria Falls and Rio were hard to make out.
- Opening Firsts from Stats could freeze the whole app with no way back: its many must-see photos were all decoded at once, taking every shared thread while a map waited on them. Photos are now decoded two at a time on a queue of their own, so the page scrolls, goes back and shows its photos.

## 1.1.0 · 2026-12-05

**Added**

- Traditional Chinese and Japanese: the whole app, its permission notes, widgets and the Watch, with the names of sights, provinces and cities and the write-ups in Places for a Lifetime in the same language. Choose it under Settings › Language, or follow the system.
- The CSV that footprint recorders export can be imported as it is, with no need to convert it to GPX first. The unshifted coordinates are read, and fixes the recorder rated more than 100 m off are left out.
- Every Road can show a start and end you choose, to the minute.
- Every Road can be narrowed to one country, province or city. Each visit is listed beside it with its dates, days and distance; pick one to see that visit alone.
- Settings has a Shortest Visit time (5 to 30 minutes). Everything recorded or imported from now on goes by it, and Tidy Tracks goes over tracks already imported with the new time.
- The figures under the globe on Places switch between World and China: countries and regions, cities, sights and days for the world; provinces, cities, sights and days for China. Under them is how much you have explored (of 243 countries and regions, or of China's 361 cities at prefecture level and above) and how far you have travelled, in times around the Earth or across China. The “Recording since” line is gone.
- Notifications in Settings has a new switch, Recording Stopped or Paused Too Long: if iOS closes Waytrace while it is recording on the move, or you swipe it away, a notification comes within about 15 minutes, and opening it carries on; a pause longer than two hours gets one reminder too. Off by default; needs location access set to Always.
- Home Screen widgets, three of them. Footprints (small) is the Earth at night turned to where you've been, beside your countries and cities. Footprint Map (medium and large) lights the countries you've visited with a light on every place; touch and hold to switch it to China or to just where you've been, and the large one adds how much you've explored and how far you've travelled. Today's Footprints (small and medium) shows how far you went today and where you are, with the route drawn as a line of light. The figures and maps update when Waytrace is opened.
- Settings › Data has Add a Place You've Been: for somewhere you went before Waytrace and have no located photo of, search for a city, sight or place and pick the day, and it becomes a visit that lights up its city, province and country like the ones you record.
- Recordings on the Trips page is now Workouts, where hikes, walks, runs and rides are kept together: how many, how far and how long at the top, with filters for the kind and the year; each card keeps to one line, what and where on the left and the date and times on the right, with distance and time marked on the map. Workouts imported from Health are listed there too, beside the ones you record; for those imported earlier, run Import Workout Routes from Health once more.
- Nine more kinds of place to choose from: café, nightlife, park, museum, entertainment, sports, lodging, medical and transit, each with its own icon. The kind is still worked out automatically and can be changed on the place's page; other visits to the same spot change with it.

**Fixed**

- Stray points from a fix thrown back and forth between far cell towers are now taken out even when several come in a row. Tidy Tracks does the same for tracks already imported.
- In English, the city count beside Cities on the Places page no longer carries a Chinese character.
- A stretch missed after a long stay, or while iOS had closed the app, is no longer always marked as a subway ride; it takes the way of travelling the phone felt at the time.
- On Stats, Every Road opened to the full map sometimes showed a different distance and day count from the card.
- English wording in several places: notes on the Visa Wallet and Travel Blind Box rows and a country's days and cities on the immersive globe were left untranslated; the passport card's title and the Expired stamp in the Visa Wallet were written twice; labels under figures were capitalised unevenly; names in a list were joined with a Chinese comma.
- A country with a long name on the Places page takes two lines instead of shrinking onto one.
- One city was sometimes split in two (“上海” and “上海市”, say), mostly for an airport at the edge of a city or a place added by hand; it is now one city.
- Simplified Chinese left over in Traditional Chinese and Japanese: the Expired stamp in the Visa Wallet follows the language (just EXPIRED in English), and so does the name in the visas' watermark; province seals use Traditional characters; Traditional Chinese writes 週 for week.
- The city on a passport's departure stamp follows the app's language, so English no longer shows 京都市.
- In English, the US visa's title in the Visa Wallet no longer runs into the days left beside it.
- The legend on the passport's footprints map and the View Map button on a trip no longer cover the Maps mark in the map's corner, and the city cards on a country page no longer touch it.
- The small line at the foot of a city stamp no longer repeats the city's name (TOKYO under TOKYO) or the date; it gives the country.
- A visa's details no longer give the issue and expiry dates twice.
- Cities on a trip card and on a country map keep the same order each time they open, and a city close to another (Kyoto beside Tokyo) keeps its name on the country map.

**Changed**

- The passport is redrawn as a book held sideways, spine at the top, with a leather cover whose foil catches the light as the phone tilts. Tap the cover to open it: the cover turns up to become the upper page, and from then on only the lower pages turn; tap the upper page to go back, or swipe. Dots under the book show where you are, with a line on how to turn. The upper page is Footprints: a world map with the countries you've visited lit and a route drawn from home to each, their flags in a row in the order you reached them, and the five continents along the foot, the ones you've been to printed in full. Below come the holder's page, with a foil seal over the corner of the photo whose colours shift as the phone tilts and a band of light that slides across the laminate, and then the visa pages, up to eight stamps to a page; arriving and leaving a country are pressed with different stamps, round, boxy, oval and octagonal side by side, each a little different in size and angle, like a passport that has really been used. What's printed in the passport follows the app's language.
- Provinces in Passport & Stamps moves to the night. The top says how many provinces you've stamped and how many cities you've been to. The province map sits in the dark: the seals you've earned glow red, the rest are a faint character, and the seals come square, round, rounded and oval. Below, a line of light strings the provinces together by date, the latest first, each with its days and cities; tap one to open that province. Tapping a seal on the map brings up a card where it's pressed again, with the first visit and the days you spent there, and a way into the details.
- Cities in Passport & Stamps moves to the night as well. The top says how many city stamps you've collected and across how many countries and regions. The stamps are laid out by country, off the paper, each glowing in its own colour, with the city's name and date no longer written again beneath it; a country with many cities shows two rows, with See All to open the rest and Collapse to fold them away. What's printed on a city stamp follows the app's language: HANGZHOU and TOKYO in English, Traditional characters in Traditional Chinese and Japanese, and the country in place of a Chinese nickname in English. Tapping a stamp brings up a card where it's pressed again, with the first visit, the days you spent there and the country; Details opens the city.
- Keepsakes in Passport & Stamps moves to the night too, off the paper. Your four corners are drawn on a dark map: the farthest north, south, east and west light up with a dashed box round everywhere you've been, and below are the city and the latitude or longitude for each, with the highest point reached set the same way. The stamps for crossing the equator, the date line and the polar circles, and for each New Year, glow on the dark at one size; those not earned yet are a faint outline. A set's progress is a line of light, and the sets not started open from "N more sets". The notes under each heading are gone. Tapping any stamp brings up a card where it's pressed again, titled with what it marks (Equator, New Year's Eve 2026, Northernmost) above the date and place; Details opens that day.
- Trip cards on Trips are more compact: the map is shorter and the calendar badge, the photos and the name and figures below are a size smaller, so more trips fit on a screen; the calendar badge no longer repeats the year, which is already in the heading above.
- The Travel Blind Box now asks first and opens second: choose how much time you have and how you want it to feel, then open the box. How long is a slim capsule slider and the feeling a row of small capsules, with no grey panel around them; the box is a little smaller, so your boarding passes show on the first screen; your choice is written on the box's luggage tag, and each change makes the box hop and the tag swing. Your Boarding Passes are now a row of small passes you swipe through, with an arrival postmark on the ones you've reached. Opening a pass puts the ticket first, with just Directions and See This Place below it and Tear It Up moved to the top corner; the route, weather, ideas and little mission sit on the night, and a trip to a single place no longer lists that place again as its itinerary.
- Stats is more compact: the story tiles are shorter with one-line titles, the map and charts are smaller, the Firsts card no longer gives its count twice, and the day dial, milestone badges and Parallel Footprints art are a little smaller, so more fits on one screen.
- Visa Wallet: with a single visa its details open straight away; the photo space on a visa shows a small emblem of hills and a road instead of a grey silhouette; the privacy note moves to adding a document and to the empty wallet.
- The “How far your distance would take you” card on Stats is redrawn. One line says where your distance has reached, with the road it follows under it. A glowing stretch of that road shows the stops on either side, with a bead where you are and the next stop lit. A last line gives the distance covered against the whole road, and how far it is to the next stop.
- The Today page is rebuilt around the day's map: it runs from edge to edge under the title in the dark, with the way you went drawn as a line of light and a bead at each place, and fades into the page. How far you went is written large over the fade, with steps and places under it and a button beside it to replay the route. The map can be looked at closely where it is: pinch to zoom and move it with two fingers, while one finger still scrolls the page; once you have moved it, a button beside the figures brings the whole route back. The separate map card and the row of figures are gone.
- The timeline on Today is no longer a column of cards but a line of light, the same light as the route on the map: each place is an icon on it, with a picture and colour of its own for a sight, a school, a mall or a café, and a bead of light where the kind isn't known; the one you are at now breathes. A place takes two lines, its name and then when you were there and the city; the way between two places is a single line of text, and the line is brightest where you travelled.
- The page for one stretch of travel is redesigned: the map fills the top with the route as a line of light, and can be zoomed with two fingers; under it are how you travelled and how far, then time, average speed and top speed in one row, with the climb as well on foot or by bicycle, then where from and where to with their times. When the same way has been travelled more than once, This Route is a calendar: the days you travelled it are lit with how long it took under each, the quickest brightest, and a day opens when you pick it.
- A place's page is redesigned: the map fills the top with the place as a point of light, and can be zoomed with two fingers; under it are what kind of place it is, its name, the day and the city, then when you arrived, when you left and how long you stayed in one row. Photos taken there sit straight on the page, and See This Day's Route and Open in Maps are together at the bottom; the Time and Location tables that repeated the same things are gone. Renaming, the kind, hiding and deleting are still under Edit.
- On Places, the four figures under the globe are written straight on the night sky, no longer in a bordered box with rules between them; the Countries & Regions, Cities and Sights headings no longer repeat the count; the note under Frequent Places is gone. The small map shown for a frequent place or a sight with no photo is a night map with the same mark as the timeline: the kind's icon, or a point of light. On a sight's card, a city and date that don't fit together leave the city alone rather than being cut off.
- The words under a trip card's map take two lines where they took three or four: the trip's name and its cities on the left, and the days, cities and photos as figures on the right.
- The Stats page is set in order: week, month and year are chosen once, on the map at the top; distance and ways of travelling share one card, with each way's share and distance under the bars; the four all-time figures (countries, cities, days recorded, visits) move to the top and are written straight on the page; and the year in footprints, the portrait, parallel footprints and the milestones are four tiles of one size, with the virtual road and the firsts still across the page. The whole page keeps to the night and the amber of the routes.
- A city opened from Places has a page of its own: the whole city at night with every place you went lit on it, then the days spent, places and visits, its sights, where you have been there, and each time you came.
- The page of a place opened from Frequent Places or Sights is redesigned: the place is a light on the night map (a place for a lifetime shows its photograph), then how many visits, the time spent in total and the month you first came, and every visit under its year, each opening that day; touch and hold a visit for its details. The full lists of frequent places and sights are on the same night.
- The country and province pages are redesigned: a night map fills the top with the country's outline and every city you went to lit on it; tap a city's light to open that city, and pinch with two fingers to zoom. Below are the days, cities and places, the cities as a row of small night maps, the sights as a row of pictures, the passport stamps still on their paper, and then every visit. The four-figure card and the grid of city stamps are gone from these pages; the city stamps are still in Passport & Stamps.
- The page for one visit to a city (those few days there) is redesigned: a night map with the places of those days lit on it, each opening that stop; below are the days, places and visits, the photos, and then the places day by day, each with when you were there and for how long, and a way to that day's route.
- The full list of countries and regions is set on the night: the countries stand straight on the page, no longer in grey cards. The filter capsules here, in Places for a Lifetime and in the list of visits show the chosen one in white, like those above the sights on Places.
- Settings is shorter: what is used often stays on the first page (recording, permissions and sync, notifications, language, passport style, adding footprints), while Privacy and Manage Data each have a page of their own; the explanations are trimmed, and how long a stop counts as a visit sits beside Tidy Tracks.
- The lights on the Places globe grow as you zoom in: still a pinprick from space, then a bead ringed in white over a country, province or city, larger the closer you are, and clear on daylight imagery too.
- The diagnostics log records more: how each run of the app ended (memory, a time limit or a crash), the memory it held, how long fixes stopped for and how long launch took, to find why a background stretch went unrecorded. The log still leaves the phone only when you export it.

## 1.0.10 · 2026-12-04

**New**

- Route replay: tap Replay on a day's map card, or the play button at the bottom of the full map, and the route is drawn in the order you travelled it, with each place appearing as you reach it and a light tap in the hand when you do. Time spent standing still is skipped; you can pause, or drag the bar. A trip's map replays the same way.
- Imported GPX tracks stamp your passport: the places a track stopped at become visits, lighting up cities, provinces and countries like the ones you record yourself.
- Tidy Tracks: in Settings › Data, removes stray points from the tracks you already have, and finds the places in GPX files imported earlier. It is safe to run again, and tracks you recorded yourself are left as they are.

**Changed**

- Settings, place details, a stretch of travel, New Trip, Edit Trip, Start Recording, your profile, the visa editor and Parallel Footprints now use the same cards as the rest of the app, with matching corners. A few things that were done by swiping have moved: a privacy zone is removed with the button on its right; each trip in Found Trips has a Not a Trip button; press and hold a friend in Parallel Footprints to stop sharing.
- The whole interface is a little tighter: cards and maps have smaller corners, the steps, distance and travel-mode cards are less tall, and the gaps between cards are evened out.
- Every Road on the Stats tab no longer needs opening: the map sits on the page, redraws as you switch between week, month and year, and has a new All for every route. Pinch and move it with two fingers; one finger still scrolls the page. The corner button opens the full map, with its filters for walking, cycling, riding and flying.
- The traveller portrait is redesigned around your own year: a ring of 24 rays, one for each hour, brighter in the hours you set out in most, with the year's distance, cities and countries under it. The rays light up around the clock the first time you see it.
- The four cards under Your Story (the portrait, how far your distance goes, firsts, and Parallel Footprints) now share one look: the same dark surface, a corner of light in each card's own colour, the same small label and type.
- In a trip or a city stay, photos now sit under the numbers and above the notes. Folded, they are a row you swipe sideways; expanded, they run down the page, with a button at the bottom to fold them again.

**Fixed**

- Inviting a friend to Parallel Footprints failed with “Cannot perform action due to region” on iCloud accounts in mainland China, which can't make an invitation link to forward. The app now invites by phone number or email through Messages or Mail instead, and says why.
- Long straight lines across the map after importing a GPX file: stray points from GPS drift, which jump far away and straight back, are now left out on import.
- Importing many days as one file no longer draws a straight line from where one day ended to where the next began. Where a flight lies between them, it is drawn as a flight.
- When a GPX file says how accurate each point is, points more than 100 metres off are no longer imported.

## 1.0.9 · 2026-11-30

**New**

- Import workout routes from Health: outdoor walks, runs, rides and other workouts that an Apple Watch or another app saved to Health come in as tracks with their routes, filling in the distance from before you installed Waytrace. Distance, travel modes, Every Road and the year in review all count them. Find it in Settings › Data. Time that is already recorded is skipped, so it is safe to run again.

**Fixed**

- With location set to “Always”, routes recorded in the background came out broken, as straight lines between a few points. The whole route is recorded in the background again.
- Parallel Footprints: the share sheet took a long time to appear after tapping Invite a Friend.
- Parallel Footprints: with a share made by an early version, the invitation couldn’t be sent to WeChat or other apps, and tapping them did nothing. The app now says so and offers a link that can be forwarded.
- Parallel Footprints: the system sharing screen showed a blank document instead of the Waytrace icon.
- In English, a few labels on Places were cut off or left in Chinese.

## 1.0.8 · 2026-11-27

**Changed**

- The immersive globe shows three levels by distance: lights and flags from far out; closer, city names and the routes you travelled, with a tap on a city flying into it; closer still, the places one by one, with a photo where there is one, each opening its page.
- Countries on the immersive globe are outlined in white, clear on desert and dry land too; close in the outlines step aside instead of cutting across the coast.
- The globe at the top of Places is smaller, so the figures and your countries are on the first screen.

**Fixed**

- A walk that paused for a few minutes showed as two separate walks on the timeline. Everything between two visits is now one journey, and its time counts only the time moving.
- Dragging the map down in the immersive globe closed the whole page.
- Places abroad imported from photos showed as “Unknown place” on the timeline and the map when the lookup had no name for them. They now show the nearby well-known city, or else the country.

## 1.0.7 · 2026-11-26

**New**

- Countries can be searched when adding a visa or choosing a nationality: by Chinese or English name, pinyin, pinyin initials or country code.
- A new setting, “Only photos with a location”. When on, downloaded or saved pictures no longer appear in the timeline, places and trips. ([#8](https://github.com/lxyeternal/PathTracker/issues/8))
- The travel blind box has more to draw from for a day out: it searches the map in three rings (in town, nearby, farther out) for sights, museums, old towns, parks and trails, not only the must-see lists.
- An immersive globe: pull down at the top of Places, or tap the globe, for the Earth at night full screen. Countries you've visited are outlined and flagged; tap a flag to fly there, and zoom in to see every road you've travelled.
- Sights in Places can be filtered by the must-see lists or by country.

**Changed**

- With location set to “Always”, all-day recording no longer keeps the location icon in the Dynamic Island; recording in the background is unchanged. ([#6](https://github.com/lxyeternal/PathTracker/issues/6))
- Moving about within one place (from one campus building to another) shows as a single visit on the timeline.
- A photo taken somewhere else (it has a location more than 2 km from the place) no longer counts as that place's photo.
- Places is redesigned: the page is a night sky with the globe at the top and your countries, cities, sights and days written beneath it; countries are shown by their flags and cities as satellite views; the passport and stamps, the visa wallet, the must-see lists and the blind box each have a row, and the must-see lists show China and the world apart, each out of 100.
- Timeline cards are two lines, and the city appears only when it changes; times, dots, the line and the cards no longer crowd each other.
- The whole app is now dark, to match the night sky of Places. The blind box page is black and warm gold too, the same light as the globe.
- The album in Places only holds what you've posted, and no longer shows as an empty section when there's nothing yet.

**Fixed**

- “Import GPX file” in Settings couldn't select .gpx files. ([#5](https://github.com/lxyeternal/PathTracker/issues/5))
- Importing from photos in mainland China found no country for places abroad, so the count of countries didn't grow. When the lookup has no answer, the country now comes from the borders the app carries. ([#7](https://github.com/lxyeternal/PathTracker/issues/7))

## 1.0.6 · 2026-11-22

**Fixed**

- People who had shared Parallel Footprints with a friend before saw an error when tapping Invite a Friend, and the invitation wasn't sent.

## 1.0.5 · 2026-11-22

**New**

- The countries in the passport are a map: each one you've visited is outlined and flagged, continents can be switched, and visited cities light up.
- Must-see places can be lit by hand, with your photos and the date.
- A place can be marked as a mall or a restaurant.
- Parallel Footprints invitations open in the app from wherever the link is tapped.

**Changed**

- The travel blind box is redrawn as a brown-paper parcel, under the same night as the must-see lists.
- A trip's photos are in one section instead of appearing twice.

## 1.0.4 · 2026-11-17

**New**

- Places of your own can be added to the must-see lists.

**Changed**

- The weekend blind box only draws places near you.
- The timeline shows the latest place first.
- Places just recorded are named before those waiting from a photo import.
- Cities abroad are shown by their name in the app's language.

## 1.0.3 · 2026-11-13

**Fixed**

- The app closed on launch on early iOS 27.2 betas.

**Changed**

- The diagnostics log records how the app last closed.

## 1.0.2 · 2026-11-11

**New**

- Every Road can be viewed for today, this week, this month or this year.
- Recording can be paused until you resume it yourself.
- Firsts count places only, and come with pictures.

**Changed**

- The travel blind box was redesigned.
- Tidying places in the background uses less battery.

## 1.0.1 · 2026-11-07

**New**

- The travel blind box: draw a boarding pass to somewhere you haven't been.
- Several photos at one place fold on the timeline.

**Changed**

- A virtual journey says that it is virtual.

## 1.0 · 2026-11-06

- Waytrace arrives on the App Store: all-day automatic recording, trips, the footprint map, the passport and stamps, the visa wallet, Parallel Footprints, the must-see lists and the Apple Watch app.
