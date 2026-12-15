<!-- i18n-source: MANUAL-ANIMEITOR.md blob:b33f5225db6596b64c3904dd5b3f27048411943d -->
# MOJ: Big-screen manual (`.animeitor`)

> **Translation note.** This manual is a translation of the Portuguese original. The command-line tools (`moj`, `moj-contest`, `moj-comp`) print their messages in Portuguese, and the command examples below are identical to the original.

This manual is for the person who **operates the big screen** of a contest on MOJ: the scoreboard on
the projector, the photos and music that animate the comeback, and the reveal ceremony.

> **Web tutorial with screenshots** (PT/EN/ES): `/contest/ajuda/animeitor.html`. To open it, click
> **📖 How this role works** on the big-screen page.
> **Technical document**: the integration through the Animeitor API is in [ANIMEITOR.md](ANIMEITOR.md). The
> legacy package (BOCA format) is in [WEBCAST.md](WEBCAST.md).

## How the role works

The role comes from the **login suffix**: an account that ends in `.animeitor` is the big-screen desk.
The administrator creates it (panel **People › Accounts**). Nobody becomes `.animeitor` through
self-registration.

The account feeds the big screen with three things: the **scoreboard** (MOJ sends it to the Animeitor
through the API — see the 📡 section below), the team **photos** and the team **music**. The account is
**not** in the scoreboard, the team list, the statistics, the balloons or the badges. It is not a
competitor.

The **administrator opens the same page with the same powers**, from the *🎥 Big screen (Animeitor)*
card on the **Home** panel, or from the link in *Event › Teams*. In a contest with shared users
(`USERS_FROM`), this is the **only** way to upload a photo or music.

## Tabs that you see

| Tab | What it is for |
|---|---|
| **Score** | The scoreboard, **always unfrozen** — also before the contest starts. This is the purpose of the role: the person who animates the comeback must see the real standings. |
| **Animeitor** | Your desk: 📡 the push to the Animeitor (scoreboards, sites, feeder, check, reveleitor), the team photos and music and, collapsed, the legacy streaming keys. |
| **Statistics** | Contest numbers (submissions per problem, languages, timeline) — good material for the breaks. |
| **Reveal** | The **experimental MOJ** ceremony (see the warning below). It is available to you at **any** time, so you can rehearse before the audience arrives. |
| **Logout** | Ends the session. |

## ⚠ The official ceremony is the Animeitor, not the MOJ page

The page `/contest/score/reveal.html` (button **Reveal**) is **EXPERIMENTAL**. Use it for a
rehearsal, for a small site, or as plan B if you cannot set up the Animeitor. The official
ceremony of an event runs on the **Animeitor, by Emílio Wuerges** — the system that this whole role
exists to feed.

The MOJ page reveals one submission per Space and, when a team's position is fixed, opens the team photo in full
screen playing the team music — the same **photos and music** that you upload here (without a photo, the
institution's crest; without music, the default one). The step by step is in `MANUAL-STAFF.md`, «Reveal by site».

The official flow is the **📡 Animeitor (big screen)** section of your desk. MOJ **pushes** the event,
the scoreboards, the submissions and the clock to the Animeitor server, and the reveal of each site
comes from there. The Animeitor animates the comeback and keeps the freeze until the reveal time.

## 📡 Animeitor through the API (the current way)

1. **Connection.** MOJ already has **its own key on the Animeitor** (the *MOJ key*). The page shows
   "MOJ key — … there is nothing to configure". The key never appears on the page. If your event uses a
   different Animeitor server, or if you received a key of your own, open "use your own key" and save
   the user and the token. Your key has priority over the MOJ key. To go back, click "delete it and use
   the MOJ key". The MOJ key works only on the default server.
2. **MOJ public URL.** The big screen fetches the photo and the music of each team from this address.
   Check it.
3. **Scoreboards and sites.** MOJ proposes the overall scoreboard, one per cohort and one per country,
   with the sites. Adjust the names and the medals, then save. The overall scoreboard always has the site
   **`Geral`**, with all the teams: this site gives the link for the **overall result** (without a site, there
   is no reveal link). If a saved configuration lost it, use **+ Overall site (all teams)** on the scoreboard.
   Its link is for you and the admin only: no site chief gets it. The overall scoreboard medals also apply in
   MOJ: in the organization reveal and on the final scoreboard (see «🏅 Medals in the MOJ reveal»). The admin
   Central warns when the overall scoreboard does not have it or when a site has no teams.
   How to fill in each field, and what to do if the sites were never set up: next section.
4. Click **📡 publish to the big screen** and **▶ start the feeder** (the clock every second and the
   submissions every 2 s). The event name is the contest id. MOJ refuses a name that already belongs to
   another MOJ contest. With the MOJ key, a new event starts with `moj-` (`moj-<contest>`): this is an
   Animeitor rule for the shared key, and MOJ adds the prefix on its own — including to a name you type. With
   your own key, the name is free. An event that already exists keeps its name (the reveal links stay valid).
5. **Check.** MOJ asks the Animeitor, site by site, if it has **all** the submissions, with the correct
   answer. MOJ does this automatically every 5 minutes during the contest and, after the end, until the
   **final check**. MOJ automatically resends anything that is missing or different. The "Check" line of
   the status shows the last result. **🔎 check now** runs the check immediately. "✓ VALIDATED" means
   that the contest is over for all sites, nothing is being judged, and the Animeitor has everything.
   Runs of teams that are outside every site are not part of the check (the page shows how many).
6. **🎬 release the reveal links to the sites.** Before the release, the desk runs the check and shows
   the result in the confirmation question. Then each site chief (and each staff member) sees the link
   of their own site, **with the check seal** ("✓ Validated", "Checked" or "⚠"). The link shows the
   answers after the freeze. ⚠ Treat it as a password.
   **Before the release**, "show the big-screen links" already lists all the links for you, with **open**,
   **copy** and the column **Gets it on release** (which site chief or staff member gets each link). Use it to
   check the scoreboards and the sites without giving anything to the sites. Each look at the links is recorded.
   The same button also releases the MOJ built-in **Reveal** (`/contest/score/reveal.html`) to the site chiefs:
   when the event is published on the Animeitor, it opens for them only after this release (and after the
   contest ends for all sites). **take the links back from the sites** closes both again.

## 🏟️ Scoreboards and sites: how to set them up

Animeitor organizes everything in three levels:

| Level | What it is | What shows up |
|---|---|---|
| **Event** | the whole MOJ contest: all submissions | — |
| **Scoreboard** (in Animeitor, a *contest*) | a part of the teams (the overall one, official × guests, a country) | its own **scoreboard link**, with **its own** ranking |
| **Site** | a subdivision of **one** scoreboard | the sites show up **together** on the scoreboard link, in the same ranking; and each site has **its own reveal link** |

Each site chief gets their site's reveal link for the local ceremony. The reveal is always per site: a scoreboard
with no site has no reveal link.

**How to choose.** Do you want the groups of teams **together** on the big screen, in a single ranking, but with a
separate reveal per group? **Sites in the same scoreboard** (the recipe "One room, with categories", below). Do you want **independent** rankings, each on its own link and never shown together with the others?
**Separate scoreboards**: usually a cohort, or **+ manual scoreboard** with the teams' login regex; each scoreboard
needs at least one site (+ site) to have a reveal link. When in doubt, use sites: it is the common case and MOJ
builds it by itself.

### The two regexes: both are about the teams' LOGIN

In the "Scoreboards and sites" table there is a regex field on the **scoreboard** (column "Teams (login
regex)") and one on **each site** (inside "N sites"). There is no regex "for the site name": **both match the
team's login**.

- The **scoreboard** regex says which teams show up on that scoreboard.
- The **site** regex says which teams of the scoreboard belong to that site.
- **One regex per line.** A team gets in if its login matches **any** line.
- Without an anchor, the regex matches anywhere in the login. Use `^` for "starts with": `^teamdf` takes
  `teamdf01`, `teamdf02`…, but not `teambrdf01`.
- Animeitor is **case-sensitive**. MOJ logins are usually lowercase; write the regex that way.

| I want | Regex (one per line) |
|---|---|
| all teams | `.*` |
| logins starting with `teamdf` | `^teamdf` |
| two login ranges in the same site | `^teamdf` and, on the next line, `^teamgo` |
| teams picked one by one | `^(time-azul\|time-verde\|time-rosa)$` |

### "Automatic": MOJ fills it in

With **automatic** ticked (the default), the field is hidden and MOJ fills it in at every publish: the regex that
already exists for that selection, or the exact list of logins. A new team gets in by itself at the next publish.
Untick it only to write the regex by hand; when you untick it, the box comes with what MOJ would use.

The proposed sites come from **Event › Sites & schools** (the `sedes` module, set up by the admin):

- each **site** registered there becomes a site of the **`Geral`** (overall) scoreboard;
- each **group/country** with sites under it becomes a scoreboard of its own, with its sites;
- with no site registered at all (a single-site contest), the overall scoreboard has only the **`Geral`** site,
  with all teams.

A site that came from there is the same site as in the rest of MOJ: the scoreboard filter, the badges and the
**staff scope** (`region:<name>`). That is why its reveal link reaches that site's chief by itself.

### One room, with categories (classes, divisions)

In MOJ, **a site is a group of teams**; it does not have to be a place. To split the categories on the big screen,
register **each category as a site**. Everything else follows by itself:

1. In **Event › Sites & schools**, **Simple** mode: one site per scoreboard you want. E.g.: "Beginner", with
   "logins that start with" `ini`, and "Advanced", with `avc`. If the logins follow no pattern, paste the list of
   logins and pick their site.
2. In **Operations › Staff › Scope of the role accounts**, whoever runs the ceremony gets **one line per site**:
   `region:Beginner` and, on the next line, `region:Advanced`. An empty scope or a group scope delivers no link
   at all: it has to be one line per site.
3. On your desk, in "Scoreboards and sites": the proposal already brings the overall scoreboard with the
   "Beginner" and "Advanced" sites (and `Geral`, with everyone). If you had saved the scoreboards before, click
   **back to the proposal**. Then **save scoreboards** and **📡 publish to the big screen**.
4. On the scoreboard link, the categories show up **together**, in a single ranking. At the ceremony, **each
   category is revealed on its own**, through its site's reveal link. When you **release the links**, the chief
   gets both. Check first in the column **Gets it on release**. If the idea is for each category to have its own
   ranking, never shown with the other, the way is separate scoreboards (above, in "How to choose").

What comes along, because it is the same site throughout MOJ: the live scoreboard filters by category, the staff
queue and the badges split by category, the "first in the site" star on the balloon becomes the first in the
category, and the statistics show each one. **Cohorts** also give one scoreboard per cohort, but they are meant
to separate official teams from guests; on the big screen a cohort scoreboard has no site and, without a site,
no reveal link. For categories, use sites.

### Forgot to set up the sites? Two ways

**Way 1 (recommended): register them in MOJ.** Ask the admin (or do it, if you are the admin) in **Event › Sites
& schools**. The **Simple** mode is enough: each site's name and "logins that start with" (comma-separated). The
preview shows how many teams each site got and who has no site. Then, on your desk:

1. In "Scoreboards and sites", click **back to the proposal**. The table is rebuilt with the new sites. Careful:
   this discards the adjustments you saved (names, medals); redo them.
2. **save scoreboards** and **📡 publish to the big screen**.
3. Check the site chiefs: in **Operations › Staff › Scope of the role accounts**, each chief must have
   `region:<site name>`, one line per site (an empty or group scope delivers no link). In "show the big-screen
   links", the column **Gets it on release** shows who will get each link.

If you do not want to lose the saved adjustments, do not use "back to the proposal": add the sites by hand
through way 2, with **exactly the name registered** in Event › Sites and the same login rule. The difference is
that the hand-made site does not follow the registered one: if the rule changes later, change it here too.

**Way 2: on the big screen only (without touching MOJ's sites).** For when the sites cannot be registered in time:

1. In "Scoreboards and sites", open **N sites** on the scoreboard (usually the overall one).
2. Click **+ site**. Give the site a **name**.
3. In the site's box, write the login regex of its teams, one per line. E.g.: `^teamdf`.
4. Repeat for each site. Keep the **`Geral`** site (all teams): it gives the overall result.
5. **save scoreboards** and **📡 publish to the big screen**.
6. For the chief to get the link: their scope, in **Operations › Staff › Scope of the role accounts**, must be
   `region:<the same name you gave the site>`, letter for letter (case does not matter). Without it, the site's
   link stays with you and the admin only, and it has to be handed over by hand. Check the column **Gets it on
   release**.

The limit of way 2: the site exists **on the big screen only**. MOJ's scoreboard, the badges, the statistics and
a regex staff scope do not know it. A hand-made site does not follow new teams either: a team added later only
shows up in it if the regex already takes it.

### Check before the contest

- **"show the big-screen links"** lists each link, with **open** and the column **Gets it on release**. Open the
  one of each site and check that the right teams are there.
- The admin **Central** warns when a site has no teams (a regex that matches nobody) or when the overall
  scoreboard does not have the `Geral` site.
- A team that no site regex takes stays in the overall result (the `Geral` site has everyone), but shows up in no
  site's reveal. That is why you check site by site.

## 🏅 Medals in the MOJ reveal

The MOJ reveal page gives out medals: when a team's position is fixed, the medal drops onto the photo screen and
stays on the team's row. Each number is the **last place** that gets the medal (gold up to 1st, silver up to 2nd,
bronze up to 4th…); a tie shares it, and a team that solved nothing gets none.

- **Overall scoreboard** (the organization reveal and the live scoreboard after the end): the gold, silver and
  bronze numbers of the overall scoreboard in «Scoreboards and sites». With no saved scoreboards, there are no medals.
- **Per site**: the **🏅 Reveal medals per site** card lists the sites, their teams and their chiefs. Set the numbers
  of each site and save; **clear** leaves the site without medals. The position is the one within the site. The site
  chief can adjust the site numbers on the reveal page, before starting; the **Changed by** column shows who changed
  them last, and everything goes to the audit log.
- A chief whose scope is not **one** site (regex, several sites) shows up in a warning below the table: their reveal
  has no medals.

On the live scoreboard the medals only show on the **final** scoreboard: after the contest is over for all sites and
the scoreboard is unfrozen.

## 🎥 Streaming keys (legacy)

The package in the BOCA format, which the old Animeitor fetched by key, is still on the desk, collapsed.

Each key becomes a **URL**. The Animeitor system (or another compatible display) fetches it in a loop
and receives the scoreboard package. Each key declares **which** scoreboard it serves: the overall one,
or the one of a specific cohort when the contest has guest teams.

1. Select the scoreboard, give the key a label (`telão principal`, `transmissão YouTube`) and create it.
2. **copy** puts the URL on the clipboard. **test** opens it, so you can make sure that the package comes.
3. The table shows **how many fetches** the key received and the **last access with IP**. This is how
   you know that the projector is really connected.

> ⚠ **The key opens the UNFROZEN scoreboard, without login.** A person with the URL sees the real
> standings during the contest. Treat it as a password: use one key per screen and **revoke all keys
> after the event**. Revocation is immediate (the key starts to answer 404, and MOJ records the attempt).

## 📷 Team photos and ♪ music

Each team can have a **photo** (it appears when the team solves a problem) and an **mp3** (it plays at
that moment). The gallery opens on the **⚠ To do** filter — exactly the teams that still have no photo
or no music.

- **⬆ Bulk upload** is the fast way: drag dozens of files. The **file name is the team
  login** (`time-alfa.jpg`, `time-alfa.mp3`). You can send photos and music together.
- The bulk upload also accepts **`.zip` packages** with the photos and the music, in any folder of the
  zip. The browser opens the package, and nothing is uploaded until you confirm. Before the upload, the
  screen shows a **check**: each file, the team that its name matches, if it is new or replaces the
  current one, and what is left out (a name without a team, a file that is not a photo or an MP3, the
  same team twice — the last one counts). Check the list and click **Upload**. The zip cannot have a
  password, and each file can have up to 20 MB.
- The server converts and resizes the **photo** (webp + thumbnail). The **music** stays as it
  was sent and must be a **real mp3** (up to 15 MB). The server checks the file, not the extension.
- **⬇ Download package (.zip)**: everything in one file (photos, music and a CSV of the teams). Give
  this file to the person who operates the display.
- The **site chiefs** (`.cstaff`) upload the photos **of their own site**. In a contest with many sites,
  let them collect the photos locally. Then you only check the to-do list.
- The site of each site chief is their filter in **Operations › Staff**. Without a filter, the site
  chief cannot change the photo or the music of any team.

### The DEFAULT photo and music

A team without a photo does not break the show: MOJ answers with the **contest default** (and the same
for the music). The card at the top of the gallery changes this default — for example, an image with
the event identity, or a jingle — or goes back to the MOJ factory default. **Only you and the
administrator** can change the default.

In the `.zip` package, MOJ copies the default photo for each team (it is small). The default music goes
**once**, at the root (megabytes × a thousand teams is too much).

### In a 🕵️ SUPER SECRET contest

The gallery works the same way. Photos and music stay visible to the people who are logged in to the
contest (big screen, site, administrator) — MOJ fetches them with **your session**. A person who is not
logged in does not see or hear anything, which is the purpose of the secret mode. The only difference
that you notice is on ♪: the browser downloads the whole track before it plays (the button shows
**⏳**), so a large music file takes some seconds to start. If you operate the big screen in this mode,
press ♪ once on each track before the contest. The second time, it plays immediately.

> If the photos show as blank in a secret contest, the server is up to date but the browser has the old
> version of the page in its cache. Reload with Ctrl+Shift+R.

## Dress rehearsal: the day before and the warm-up

Many contests run a **warm-up** before the official contest — same room, same accounts, same address.
It is the dress rehearsal of the room and, thus, of the big screen. The scoreboard fills with real
submissions, so this is the time to aim the projector, run the webcast key on the Animeitor **for
real**, and see the photos and the music come up on the wall. A big screen that you tested only with an
empty scoreboard is a big screen that you did not test.

> Nothing that you set up is lost when the warm-up is promoted to the official contest: **keys, photos,
> music and the defaults** are contest configuration, not round data. What MOJ archives is the round —
> its scoreboard and its submissions, which stay available as a closed round.

The checklist for the day before, in order:

1. Check the **connection** (the MOJ key or your own), **publish**, and start the **feeder**. Open the
   public link of each scoreboard on the computer that will project.
2. Open the gallery on **⚠ To do** and chase the missing photos (ask the site chiefs).
3. Set the **default photo and music** with the event identity.
4. Download the **.zip** and keep it on the show computer as plan B.
5. **Rehearse** the reveal page and test the sound on the room audio.
6. During the **warm-up**: put the real screen on the wall and watch it fill — photos, music,
   scoreboard and the **Check** line in agreement.
7. At the ceremony time: wait for **✓ VALIDATED**, then **release the reveal links** to the sites.
8. If you used legacy streaming keys: **revoke all of them** after the event.

## What `.animeitor` does NOT do

| Attempt | Answer |
|---|---|
| Submit a solution / see a statement | Refused (the account does not compete) |
| Print queue, balloons, competitor file | Refused (these belong to `.staff`) |
| Credential badges (passwords) | Refused (these belong to `.cstaff`) |
| Answer a clarification / publish news | Refused |
| Photo or music of a ROLE account (staff, judge…) | Refused — roles are not teams |
| Any administration page | Refused |

> ⚠ **Two differences that surprise people**: unlike the room staff, `.animeitor` does **not** see
> contest documents before the start, and does **not** see an archived round that is not published. If
> you need the problem set to prepare the screen, ask the administrator to publish it.

## Summary table: big screen × site

| Action | `.animeitor` | `.cstaff` (site) | `.staff` (room) |
|---|:---:|:---:|:---:|
| See the photo/music gallery | All teams | Only the site | Only the site |
| Upload/replace/remove a photo and music | Yes | Yes (only the site) | **No** |
| Download the `.zip` package | Complete | Limited to the site | **No** |
| Change the contest **default** photo/music | **Yes** | No | No |
| Publish to the Animeitor, feeder, **check** | **Yes** | No | No |
| Release the reveal links | **Yes** | Receives the link of the site, with the check seal | Same |
| Medals in the MOJ reveal | **Yes** (all sites) | Adjusts the site ones, on the reveal page | No |
| See/create/revoke **webcast keys** (legacy) | **Yes** | No | No |
| Scoreboard | Always unfrozen | Frozen | Frozen |
| Statistics | Yes | No | No |

**`.foto` and `.musica`** (roles with a scope, 2026-11-09): they open this same page and see the gallery **of their
scope only** (Operations › Staff). `.foto` only uploads, replaces or removes **photos**; `.musica`, only **music** —
the button of the other type does not appear, and the batch rejects what the account cannot upload. Without a
scope, they see no team. They do not change the contest default, publish to the Animeitor or see the webcast keys.

## Pointers

- **[ANIMEITOR.md](ANIMEITOR.md)**: the integration through the API (MOJ key, scoreboards/sites, feeder,
  check, reveleitor) and the technical decisions.
- **[WEBCAST.md](WEBCAST.md)**: the protocol of the legacy package (BOCA format).
- **[MANUAL-STAFF.md](MANUAL-STAFF.md)**: the room staff and the site chief — the people who share the
  big-screen page with you.
- **[MANUAL-ADMIN.md](MANUAL-ADMIN.md)**: the organizer — the person who creates your account and
  publishes the documents.
