# Sailboat retrospective page

A 3D sailboat retrospective board. Pick a part of the scene (wind, sun, anchor, rocks or island) and add notes for that part of the retro. Everyone on the same board sees the notes and each other's pointers live. Each pointer carries a small sailor and the person's name.

**Site:** https://cottagehop.github.io/Sailboat-Retrospective/ once GitHub Pages is turned on for this repository (see [Deploying](#deploying)).

| Part | Question |
| --- | --- |
| Wind | What moved us forward? |
| Sun | What felt good? |
| Anchor | What held us back? |
| Rocks | What risks are ahead? |
| Island | Where are we headed? |

## Using it

- Opening the site starts a board. The address gains `?board=…`. Send that link to your team with **Copy link**.
- Anyone who has the link can read, add, edit and delete that board's notes. There is no sign-in.
- Notes carry no name. People on the board can still see who else is there and which part each person has open, so notes are not anonymous in a small group.
- Select your name chip to change the name others see or to start a new board. The bare address reopens the board this browser used last.
- **Export** saves the board as a PDF report or a Markdown file, or copies it as plain text. Afterwards it offers to delete the exported notes from the board. See [Exporting](#exporting).
- A board's notes are deleted 15 minutes after the last person leaves it. The board says so where notes are written and in the Export menu. See [Automatic deletion](#automatic-deletion).
- Drag to look around, scroll or pinch to zoom, and select a part of the scene or the bar at the bottom to open its notes.

## How it works

Everything is in one file, `index.html`. There is no build step.

- **Scene:** [three.js](https://threejs.org/) r149 from cdnjs, with custom shaders for the sea, sky and underwater view. If WebGL or three.js is unavailable the page falls back to a flat layout and notes still work.
- **Notes:** a Supabase table, `retro_notes`, that the browser cannot touch directly. Row level security is on with no policies. The page calls four database functions: `retro_list`, `retro_save` and `retro_remove`, each scoped to the board id in the link, and `retro_policy`, which takes nothing and returns the deletion rule.
- **Automatic deletion:** the database records when each board was last open, and a job inside the database deletes boards nobody has had open for 15 minutes. See [Automatic deletion](#automatic-deletion).
- **Who is here, and pointers:** one Supabase Realtime channel per board, `retro:<board>`. Presence carries a name, a colour and the open part. A pointer travels as a point in the 3D scene, so each viewer sees it where it belongs from their own camera. Pointers are sent only while someone else is on the board, only when the pointer really moves, at most about seven times a second, and more slowly as a board fills.
- **Export:** made in the browser with no extra library. See [Exporting](#exporting).
- **Fonts:** Spectral and Schibsted Grotesk from Google Fonts.

The same file also runs as a Claude artifact. There it uses Claude's own shared storage and presence and never contacts Supabase.

## Exporting

**Export** in the header offers three ways out of a board:

- **PDF report.** A designed report with a picture of the scene, a count for each part, and every note under its question. A board that fits is laid out on one page, in two columns if needed; a larger board runs over as many pages as it takes. The paper size follows the browser's language: US Letter for the United States, Canada and a few other places that use it, A4 elsewhere.
- **Markdown file.** A heading for each part and a bullet for each note, for a wiki, GitHub or Notion. Note text is escaped so it shows as written, and links stay links.
- **Copy as text.** The same content as plain text on the clipboard.

The PDF is built in the page. Each page is drawn on a canvas, so emoji and any script in a note look the same as on screen, and stored as a picture. The same text is laid over it invisibly, so it can be selected, searched and read aloud; that hidden layer covers Latin text, so other scripts and emoji appear in the report but are not selectable. On a phone the file goes to the share sheet when the browser offers one, otherwise it downloads.

An export holds the notes and the date. It does not hold the board link, people's names or who wrote what.

### Deleting the notes after an export

Once a file has been saved or shared, or the text has been copied, the Export menu offers to delete the notes that were in that export. Nothing is deleted until someone presses the button and then confirms.

- The notes are deleted for everyone on the board and cannot be brought back, so open the export first. The page cannot see whether a downloaded file really arrived, which is why it asks instead of deleting by itself.
- Only notes that still read as they did in the export are deleted. A note that someone added or edited after the export stays on the board, and the menu says how many were kept.
- If some notes cannot be deleted, for example because the connection dropped, they stay on the board. The menu says how many went and offers the rest again.
- In the Claude version, people who can only view the board are not offered the delete.
- A deleted note leaves the `retro_notes` table at once. Supabase's [daily backups](https://supabase.com/docs/guides/platform/backups) of the project still hold it until they age out: 7 days on the Pro plan.
- A board with no notes has nothing in `retro_notes`. The id of the board and the time it was last open stay in `retro_boards` until it has been closed for 15 minutes ([automatic deletion](#automatic-deletion)). The link still opens, on an empty board.

## Automatic deletion

On this deployment a board's notes are deleted 15 minutes after the last person leaves it.

- **How the database knows a board is open.** A page cannot tell a server that it has been closed, so it works the other way round. An open page asks for its board about once a minute, and each request records the time against the board (`retro_boards.seen_at`). Saving or deleting a note records it too. A tab in the background keeps asking, so it still counts as open.
- **What deletes the notes.** A function in the database, `retro_sweep()`, is scheduled every minute. It deletes every board whose last request is older than `retro_wait()`, notes and all. It runs inside the database, so it does not depend on anybody's browser doing something as it closes.
- **What counts as leaving.** Anything that stops a page asking: closing the tab, losing the connection, a laptop going to sleep, a phone locking or switching apps. If every page on a board is silent for 15 minutes the notes are gone, even if a tab is still open somewhere. A page that comes back later finds the board empty and says why. A reload or a short drop is well inside the wait.
- **The board tells people.** The notes panel and the Export menu state the rule. The page asks the database for it (`retro_policy()`), and the database reports it only while the sweep has run within the last five minutes, so the page does not promise a deletion that is not happening.
- **The link stays valid.** A deleted board is simply empty, and can be started again on the same link.
- **Backups.** Deletion removes the rows from the live tables at once. Supabase's [daily backups](https://supabase.com/docs/guides/platform/backups) hold whatever was in the database when each backup was taken, until that backup ages out: 7 days on the Pro plan. A retro that is in progress when a backup runs is in that backup.
- **In the browser.** No notes are kept in the browser's lasting storage. If sharing cannot load, notes are held for that tab only and go when it closes. The browser does keep the id of the last board it opened and the name and colour you chose.
- **The Claude version** has no scheduled job and does not delete notes this way. There, use [the delete offered after an export](#deleting-the-notes-after-an-export).

To change the wait, redefine `retro_wait()` (its privileges are kept):

```sql
create or replace function public.retro_wait() returns interval
language sql stable set search_path = '' as $$ select interval '1 hour' $$;
```

To stop deleting, unschedule the job with `select cron.unschedule('retro-sweep');`. Within five minutes the database stops reporting the rule, and open pages stop showing it within about ten minutes after that. `select * from public.retro_sweeps;` shows when the sweep last ran and how many notes it has deleted in all.

## Configuration

The `SITE` block near the top of the script in `index.html` holds the Supabase project URL and its publishable key:

```js
const SITE = {
  supabaseUrl: 'https://<project-ref>.supabase.co',
  supabaseKey: 'sb_publishable_…',
  supabaseLib: 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.119.2/dist/umd/supabase.js',
};
```

The publishable key is meant to be public. Never put a secret or `service_role` key in this file.

To point the site at another Supabase project, run [`supabase/schema.sql`](supabase/schema.sql) in that project and change the two values above. Realtime needs public channels allowed, which is the default for a new project.

The schema file creates `retro_sweep()` but does not schedule it, so a new project keeps notes until someone deletes them. To turn [automatic deletion](#automatic-deletion) on, run the commented lines at the end of that file: they enable Supabase Cron and schedule the sweep every minute.

## Security model and limits

- The board id is the only credential: 22 random characters, about 128 bits. Treat a board link like an unlisted document link. Anyone who has it can change the board, and there is no way to revoke one link without starting a new board.
- Limits enforced in the database: 2,000 characters a note, 500 notes a board, about 250,000 notes in all.
- Four functions (`retro_list`, `retro_save`, `retro_remove`, `retro_policy`) run as `security definer` and are callable without sign-in. Supabase's security advisor reports this ([lint 0028](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable)). It is intended here: the functions are the whole public surface, and they validate every argument. `retro_sweep` and `retro_wait` cannot be called through the API, and the three tables cannot be read or written through it.
- Names, colours and pointer positions come from other people's browsers and are treated as untrusted: names are shown as plain text, colours must be plain colour values, and positions must be three finite numbers.
- The site is public and needs no sign-in, so anyone can send requests to the Supabase project. Supabase rate limits apply. Keep the organization's spend cap on so unexpected traffic cannot turn into charges.
- Realtime usage counts against the project's message quota: each broadcast counts once when sent and once for every person who receives it.
- Notes last until someone deletes them, one at a time or together [after an export](#deleting-the-notes-after-an-export), or until the board has been closed everywhere for 15 minutes ([automatic deletion](#automatic-deletion)).
- A board lives for as long as something keeps asking for it. Anyone who has the link can keep a board alive, on purpose or by leaving a tab open. Automatic deletion limits how long a forgotten board lasts. It is not a defence against someone who holds the link.
- The page asks search engines not to index it (`noindex`), so a board link that is posted somewhere is less likely to end up in search results.

## Deploying

GitHub Pages serves the repository as it is:

1. Open **Settings → Pages**.
2. Under **Build and deployment**, choose **Deploy from a branch**.
3. Choose the `main` branch and the `/ (root)` folder, then save.

The empty `.nojekyll` file tells Pages to publish the files without running Jekyll.

## Running locally

Serve the folder with any static file server and open it:

```sh
python3 -m http.server 8000
# then open http://localhost:8000/
```

A local copy talks to the same Supabase project as the live site, so boards made locally are real boards.

## Credits

- [three.js](https://github.com/mrdoob/three.js) (MIT)
- [supabase-js](https://github.com/supabase/supabase-js) (MIT)
- [Spectral](https://fonts.google.com/specimen/Spectral) and [Schibsted Grotesk](https://fonts.google.com/specimen/Schibsted+Grotesk) (SIL Open Font License)

The sailor figure and all scene artwork are original to this project.
