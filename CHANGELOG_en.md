# Changelog

What changed in each version of Waytrace: what's new, what was adjusted and what was fixed. Newest first.

[简体中文](CHANGELOG.md) · [Back to the README](README_en.md)

---

## Next version

**Added**

- The CSV that footprint recorders export can be imported as it is, with no need to convert it to GPX first. The unshifted coordinates are read, and fixes the recorder rated more than 100 m off are left out.
- Every Road can show a start and end you choose, to the minute.
- Every Road can be narrowed to one country, province or city. Each visit is listed beside it with its dates, days and distance; pick one to see that visit alone.
- Settings has a Shortest Visit time (5 to 30 minutes). Everything recorded or imported from now on goes by it, and Tidy Tracks goes over tracks already imported with the new time.
- The figures under the globe on Places switch between World and China: countries and regions, cities, sights and days for the world; provinces, cities, sights and days for China. Under them is how much you have explored (of 243 countries and regions, or of China's 361 cities at prefecture level and above) and how far you have travelled, in times around the Earth or across China. The “Recording since” line is gone.
- Notifications in Settings has a new switch, Recording Stopped or Paused Too Long: if iOS closes Waytrace while it is recording on the move, or you swipe it away, a notification comes within about 15 minutes, and opening it carries on; a pause longer than two hours gets one reminder too. Off by default; needs location access set to Always.
- Home Screen widgets, three of them. Footprints (small) is the Earth at night turned to where you've been, beside your countries and cities. Footprint Map (medium and large) lights the countries you've visited with a light on every place; touch and hold to switch it to China or to just where you've been, and the large one adds how much you've explored and how far you've travelled. Today's Footprints (small and medium) shows how far you went today and where you are, with the route drawn as a line of light. The figures and maps update when Waytrace is opened.
- Settings › Data has Add a Place You've Been: for somewhere you went before Waytrace and have no located photo of, search for a city, sight or place and pick the day, and it becomes a visit that lights up its city, province and country like the ones you record.

**Fixed**

- Stray points from a fix thrown back and forth between far cell towers are now taken out even when several come in a row. Tidy Tracks does the same for tracks already imported.
- In English, the city count beside Cities on the Places page no longer carries a Chinese character.
- A stretch missed after a long stay, or while iOS had closed the app, is no longer always marked as a subway ride; it takes the way of travelling the phone felt at the time.
- On Stats, Every Road opened to the full map sometimes showed a different distance and day count from the card.
- English wording in several places: notes on the Visa Wallet and Travel Blind Box rows and a country's days and cities on the immersive globe were left untranslated; the passport card's title and the Expired stamp in the Visa Wallet were written twice; labels under figures were capitalised unevenly; names in a list were joined with a Chinese comma.
- A country with a long name on the Places page takes two lines instead of shrinking onto one.

**Changed**

- The lights on the Places globe grow as you zoom in: still a pinprick from space, then a bead ringed in white over a country, province or city, larger the closer you are, and clear on daylight imagery too.
- The diagnostics log records more: how each run of the app ended (memory, a time limit or a crash), the memory it held, how long fixes stopped for and how long launch took, to find why a background stretch went unrecorded. The log still leaves the phone only when you export it.

## 1.0.10 · In review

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
