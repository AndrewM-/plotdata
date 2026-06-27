# PlotData — User Manual

**Version:** 0.2.12
**Platform:** Android
**Last updated:** 2026-06-18

This guide covers every screen and feature in PlotData. It is bundled inside the
app, so it is always available offline in the field (About → User Manual).

Use the **Contents** button (top-right of this screen) to jump to any heading.

---

## 1. What PlotData is for

PlotData records **plant species observations within survey plots**. It is the field companion to ArcGIS FieldMaps, Qfield or SMASH, which capture the *spatial* plot outline and attributes; 

PlotData captures the *species-level* data those tools cannot. Other teams record species lists on paper, use toughbooks with MS-Excel or use ESRI Survey123.  All of these other ways of collecting species data are slow and fragile.

All data lives in a single **`.scdb` file** — a SQLite database you keep on the
device or a geek can recover in an emergency (try that with an ESRI system). A file holds one or more **projects**; each project holds **sites** (plots); each site holds **plant records**; records and sites can have **photos**. 

```
.scdb file
 └─ Project
     └─ Site (plot)
         ├─ Plant record ── photos
         └─ Site photos
```

> **Keep backups.** PlotData is free, open-source software provided with no
> warranty. Export your data regularly (see [Exporting a project](#9-exporting-a-project))
> and keep a copy off the device.

---

## 2. The File Hub (home screen)

![File Hub](images/home_screen.png)

The first screen is the **File Hub**. From here you:

- **Open .scdb file** — opens the Android file picker. The picker starts in the
  folder of your most recently opened file; otherwise in
  `Internal storage/plotdata/projects`. A valid file takes you straight to its
  Projects list.
- **New .scdb file** — creates a blank database in
  `Internal storage/plotdata/projects/{name}.scdb` (visible over USB). If "All
  files access" has not been granted, PlotData **warns before saving to
  app-private storage** (not USB-visible, lost on uninstall, and a source of
  confusing same-named copies) and offers **Grant access** to save to shared
  storage instead. A new file has no species — import one before recording
  (see [Species lists](#10-species-lists-import--management)).
- **Import species list** — jumps to the species importer for the open file
  (open a file first).
- **Recent Projects** — up to five recently used *projects* (not just files). Each
  row shows the project name, the filename, when it was last used, and its
  **storage location** ("Shared · plotdata/projects" vs "App-private storage") so
  two same-named files are distinguishable. A **⚠ warning** appears when the same
  filename exists in **two different folders** ("check this is the live copy") —
  your guard against editing a stale duplicate. **Long-press** a row for **Open**,
  **Remove from list** (drops the entry, keeps the file), or **Delete file from
  device…** (deletes the `.scdb` and its working files, after confirmation).
  Merely *viewing* a site bumps its project to the top, and the list matches on
  the full path, so a single file that backs several projects is **not** flagged.
  If a file has moved, PlotData **asks** before removing the entry.
- **View crash log** — shows recent internal errors with a copy option, for
  reporting problems.

**Overflow menu (⋮, top-right):**

| Item                        | What it does                                                                                                                           |
| --------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| **Species lists**           | Manage the named species lists in the open file ([§10](#10-species-lists-import--management)).                                         |
| **Name-confidence options** | Edit the identification-confidence vocabulary ([§11.2](#112-name-confidence-options)). Works with no file open — the list is app-wide. |
| **About**                   | Version, storage status, database compaction, crash log, licence, and this manual.                                                     |

**If a file will not open**, PlotData explains why: an incompatible schema
version, or a file with no species list. Pick another file or re-prepare it.

---

## 3. Projects

![Projects](images/project_list.png)

The **Projects** screen lists every project in the open file (the filename is
shown under the title). Each row shows the project name, its plot source system,
the source filename if set, and plot/record counts.

**PlotData** is not a mobile GIS system like ESRI FieldMaps or Qfield.  It does not show you where you are or record your tracks, it only gathers species lists for a place.  It is meant to be used with a mobile GIS and that is why you should enter the name of the GIS project.

- **Tap** a project to open its sites.
- **+** (bottom-right) creates a new project.
- **Long-press** a project for **Edit** or **Delete**. Deleting warns how many
  sites and records will go with it. All deletes are *soft* — data is hidden, not
  destroyed, and can be recovered on the desktop.

> The Projects screen is global/blue. Export lives one level deeper, on the Sites
> screen, so it is always clear which project you are exporting.

### 3.1 Creating or editing a project

![New project](images/project_entry.png)

| Field                | Required | Notes                                                                                                                |
| -------------------- | -------- | -------------------------------------------------------------------------------------------------------------------- |
| Project name         | Yes      | Max 100 characters.                                                                                                  |
| Plot source system   | Yes      | SMASH, FieldMaps, or Other.                                                                                          |
| Plot source filename | No       | The expected `.gpap`/source file — helps desktop merge verification.                                                 |
| **Species list**     | No       | The named species list this project searches ([§10](#10-species-lists-import--management)). "(none)" until assigned. |
| **Field set**        | No       | The custom fields recorded against each plant ([§11.1](#111-field-sets-reusable-custom-field-schemes)).              |
| Notes                | No       | Free text.                                                                                                           |

The **Species list** and **Field set** pickers each open a chooser listing the
available items with counts, a **(none)** option to clear, and a shortcut to
**import a new one**. Saving returns to the Projects list; open the project to
reach its sites.

---

## 4. Sites

![Sites](images/site_list.png)

The **Sites** screen (teal) lists the plots in the current project, newest first,
each showing site number, survey date, surveyor and record count.

- **Search** box filters by site number; the **✕** clears it.
- **+** creates a new site.
- **Photo report** icon (photo-library, top-right) opens an **in-app, filterable
  report** of the project's sites and records with their photos shown in context
  ([§9.1](#91-the-in-app-photo-report)).
- **Export / Report** icon (⬆ share, top-right) exports **this project**
  ([§9](#9-exporting-a-project)).
- **⋮** overflow → **Project details** to edit the project.
- **Long-press** a site for **Edit** or **Delete** (delete warns of the record
  count).

### 4.1 Creating or editing a site

![New site](images/site_entry.png)

| Field       | Required | Notes                                                                                     |
| ----------- | -------- | ----------------------------------------------------------------------------------------- |
| Site number | Yes      | Unique **within this project**. Trimmed, max 50 chars. A voice-input button is available. |
| Surveyor    | No       | Pre-filled from your last entry.                                                          |
| Survey date | No       | Date picker, defaults to today.                                                           |
| Notes       | No       | Free text.                                                                                |

- **Session chips:** site numbers you have entered this session appear as chips
  above the field — tap one to copy it in (handy when the same number recurs
  across projects).
- The **same site number is allowed in a different project**, but a duplicate
  *within* the project is blocked with an inline message.

---

## 5. Recording plants — the Species List screen

![Site Detail](images/site_detail_modeb.png)

This is where you spend most field time. It has three zones, top to bottom:

1. **Banner** — project name (small) and site number (large, high-contrast).
   **Long-press the site number** to suspend / restore this site's mandatory
   fields — see [§5.5](#55-suspending-mandatory-fields-bare-lists--photo-runs).
2. **Species entry panel** — always visible; never scrolls away.
3. **Plant records list** — everything recorded at this site, newest first.

**App-bar buttons:**

| Icon           | Action                                                                                                              |
| -------------- | ------------------------------------------------------------------------------------------------------------------- |
| Full-screen    | Opens the [big site-number display](#7-the-full-screen-site-display) for reading aloud / cross-checking with SMASH. |
| 🔍 recall      | Opens the [Scientific-name recall sheet](#6-the-scientific-name-recall-sheet).                                      |
| ⚙ settings     | Switches species-entry mode (two-dropdown ⇄ single-box).                                                            |
| ⌄ / ⌃ collapse | Hides the entry panel and expands the records list to fill the screen.                                              |

**Plant record rows** show the scientific name (italic), a compact subtitle, a
specimen-collected marker if set, and the entry time. **Tap a row** to open its
[detail screen](#8-editing-a-plant-record-record-detail). There is no delete
button here — records are removed from Record Detail only, and always by
soft-delete.

**Collapsed view (⌃):** hides the entry panel and shows each record's **field-set
values** inline — a clean, read-friendly species list for reviewing a site.

### 5.1 Mode A — two dropdowns (genus → species)

![Two-dropdown entry](images/site_detail_modea.png)

Best when working through a large genus.

1. **Genus** — a searchable list (type to filter from the start of the name),
   ordered by how often you record each genus.
2. **Species** — enabled after a genus is chosen; shows that genus's epithets,
   frequency-sorted.
3. The full name appears as a read-only confirmation, then any **field-set
   fields** to fill.
4. **Add record** saves and clears.
- **Genus-only ID:** leave the species blank to record just the genus.
- **`sp.` / `spp.`:** the species list always offers these two shorthand entries
  (an unidentified species / several species), so repeat sightings of the same
  unknown line up consistently.

### 5.2 Mode B — single-box search

![Single-box search](images/species_search_sections.png)

A - switches between 



Best when you know the name or a distinctive fragment.

1. **Search box** — type any part of the name; multiple words all have to match.
   The hint shows the project's assigned list name.
2. **Results** appear in two labelled sections:
   - **In this project** — species already recorded here (subtly tinted), up to 5.
   - **The list** (named after the assigned list) — everything else, up to 10,
     with a *"keep typing to narrow"* hint when more match.
3. Pick a result, fill any field-set fields, **Add record**.

**Match mode (⚙ in the search box):** choose how typed text matches —

| Mode                   | "euc sal" finds      | "euc" finds                                 |
| ---------------------- | -------------------- | ------------------------------------------- |
| **Contains** (default) | *Eucalyptus saligna* | *Eucalyptus*, *Leucopogon*, … (anywhere)    |
| **Starts with**        | *Eucalyptus saligna* | *Eucalyptus …* only (anchored to the genus) |

![Match-mode menu](images/match_mode_menu.png)

The choice persists between sessions.

> **Searching by common name:** even though rows show the **scientific name only**,
> typing a common name or family *still finds* the species (matched behind the
> scenes). To browse by common name or family deliberately, use the
> [recall sheet](#6-the-scientific-name-recall-sheet). The common name and family
> of a chosen species are shown on [Record Detail](#8-editing-a-plant-record-record-detail).

### 5.3 Working names (red rows + photo recall)

![Working-name row](images/working_name_tint.png)

When you cannot put a final name to a plant, record it under a provisional
**working name** (set a record's name confidence to **Working name** on Record
Detail). After that, any search row for that name is tinted **red** in Mode B.

**Long-press a red row** to open a read-only viewer of *every photo of that
working name in the project* — so you can check "is this the same plant I called
X last time?" If there are no photos yet, it says so. The red tint and photo
recall clear automatically once no record still uses that name as a working name.

### 5.4 Field-set fields (custom fields)

If the project has a **field set** assigned, its fields appear under the chosen
species. Types: text, whole number, decimal, and **combo** (suggests preset
values but accepts anything you type, e.g. `5+` or `~30`). Mandatory fields carry
a red asterisk and block **Add record** until filled. Values are stored with the
record and appear in the collapsed site view, on Record Detail, and in exports.

A field with a **default value** arrives pre-filled on each new record (see
[§11.1](#111-field-sets-reusable-custom-field-schemes)); pressing **Add record**
stores that default even if you never touch the field. To record without any
field data at all, see
[§5.5](#55-suspending-mandatory-fields-bare-lists--photo-runs).

### 5.5 Suspending mandatory fields (bare lists & photo runs)

Sometimes you want a species list with **no field data** — a quick list of plants
seen *between* plots, or a run of herbarium photos — without being stopped by the
field set's mandatory fields.

**Long-press the site number** in the banner to suspend mandatory fields for that
site. While suspended:

- the field-set fields **grey out** and become inactive, and **Add record** no
  longer requires them;
- records save with the **name (and any photos) only** — no custom field values;
- the banner shows a **“Mandatory fields off”** note with a rule icon as a
  reminder.

The setting is **per site** and is **remembered** — it stays off (and the fields
stay greyed) when you leave and reopen the site, until you long-press the site
number again to restore it. Records you already saved are unaffected.

---

## 6. The Scientific-name recall sheet

Opened with the 🔍 icon on Site Detail. This is a **lookup aid**, not a data-entry
path — it helps you recover a scientific name, then drops it into the entry boxes.
It uses the common-name / family / status data that came in with a **multi-column**
species list (see [§10.2](#102-multi-column-import-column-mapping)). A bare
scientific-name-only list has nothing to recall from, and the sheet says so.

A segmented toggle at the top switches between up to three modes:

### 6.1 Family

![Recall — family](images/name_recall_family.png)

A single scrolling list of **families** (tinted headings) each followed by their
**genera**, with a quick-filter box to jump to a family. Tap a **genus** to seed
it and flip entry to **two-dropdown** mode. Useful when a genus has moved between
families (e.g. *Acacia*: Mimosaceae → Fabaceae).

### 6.2 Common name

![Recall — common name](images/name_recall_common.png)

A *contains* search over common names, shown as two columns (common name ↔
scientific name). Tap a row to seed the **scientific name** and flip entry to
**single-box** mode. The ✕ clears the search.

### 6.3 Status — threatened & weed species

![Recall — status](images/name_recall_status.png)

Appears only when the assigned list carries **threatened** or **weed** species. It
lists those species **sorted to keep congeners together** — the point being that a
rare threatened species is easily mistaken for a common look-alike in the same
genus, so a glance before entry primes your eye. Each row shows the scientific
name (**bold** when threatened), the common name, and **National / State / Weed**
pills. Tap to seed the name (single-box mode).

When the list has *both* threatened and weed species, a filter chip row —
**All / Threatened / Weeds** — narrows the list (hidden when there is only one
kind, where filtering would do nothing).

---

## 7. The full-screen site display

![Site display](images/site_display.png)

The full-screen icon on Site Detail shows the **site number as large as the screen
allows** on a near-black background, with the project name above it. It locks to
landscape, forces maximum brightness, and reads the number aloud for
accessibility. **Tap anywhere** to dismiss; orientation and brightness are
restored. Use it to read a site number from a distance or cross-check against
SMASH/FieldMaps.

---

## 8. Editing a plant record (Record Detail)

![Record Detail](images/record_detail.png)

Tap any record on Site Detail to open it. Here you can:

- **Correct the scientific name** — read-only by default (so a stray tap can't
  change it); tap the ✎ pencil to edit. A corrected name is split into
  genus/epithet, registered in the project's list, and saved on the record. Use
  this for misidentifications, renamed genera, or species not in the imported list
  (e.g. a naturalised exotic).
- **Common name & family** — shown read-only when the list carries them.
- **Field-set fields** and **Notes** — editable.
- **Name confidence** — a managed dropdown that also accepts free text. Setting it
  to **Working name** flags the name across the project (see [§5.3](#53-working-names-red-rows--photo-recall));
  the standard options are editable in [Name-confidence options](#112-name-confidence-options).
- **Specimen collected** — a checkbox; this is the only place it can be set.
- **Photos** — a thumbnail strip with an inline camera button. New photos are
  saved to **accessible shared storage** (`plotdata/photos/<project>/records`, and
  `…/sites` for site photos) when "All files access" is granted — so they are
  USB-visible and show in the Gallery — falling back to app-private storage
  otherwise. See [§9.2](#92-reports--photos-in-accessible-storage).
- **Delete** — soft-delete, with confirmation.

Your edits are saved when you press **Save**, the back button, *or* the Android
back gesture — a corrected name is never lost by backing out.

---

## 9. Exporting a project

![Export sheet](images/site_list_export.png)

Export is **per project**. Open the project's **Sites** screen and tap the
**Export / Report** (share) icon. The sheet names the project and shows its site,
record and photo counts plus an estimated size.

- **Create & Share Export** builds a ZIP and hands it to the Android share sheet
  (email, Drive, Files, Bluetooth, …). The ZIP holds `backup.json` (all of the
  project's data, including soft-deleted rows) and the project's photos.
- **Final export** toggle — for a completed survey. It additionally bundles two
  ready-to-use reports — a word-processor **species report** (`species_report.html`)
  and a **spreadsheet** (`records.xlsx`, one row per plant record, ready to open in
  Excel and pivot) — and prefixes the filename `final_` instead of `progress_`. The
  filename also carries the project name, so a folder of exports groups by project
  at a glance.
- **Update report in storage** writes (and overwrites) a single, phone-readable
  **HTML report** for the project into shared storage — see
  [§9.2](#92-reports--photos-in-accessible-storage). An export refreshes it too.

A size warning appears past ~25 MB (some mail servers reject large attachments —
share via Drive or Files instead). Errors offer a **Copy details** button.

> There is no whole-file export — you always export one project at a time.

### 9.1 The in-app photo report

Reached from the **photo-library icon** on the Sites screen — a read-only,
scrollable view of the whole project: each site with its photos, then each record
with its name, name-confidence/specimen **badges**, field-set values, notes and
photos shown **in context**. Tap any thumbnail for the full-screen viewer. A
**"Photo records only"** filter hides records without photos, for quickly
reviewing photographed plants or confirming an identification. Because it reads
the image files directly, **every photo displays** regardless of where it is
stored — making this the reliable way to view photos in context *on the phone*.

### 9.2 Reports & photos in accessible storage

So you can confirm identifications with others or move data to a PC, PlotData
keeps the following in shared storage (USB-visible) when "All files access" is
granted:

- **Photos** at `plotdata/photos/<project>/sites` and `…/records`.
- A single **HTML report** at `plotdata/photos/<project>/<project>_report.html`,
  refreshed by **Update report in storage** (and by any export). It **links** to
  the photos beside it, so **copying the whole `<project>` folder to a PC** and
  opening the HTML shows the report with all its photos. (On the phone a browser
  can't load those linked images out of shared storage — use the in-app report in
  [§9.1](#91-the-in-app-photo-report) instead.) The file uses a fixed name and is
  overwritten in place, never timestamped.

Both the HTML report and the export's `backup.json` carry **provenance metadata**
(app version, source `.scdb` name, generated time, purpose) so a renamed file's
origin and purpose are never lost.

---

## 10. Species lists — import & management

A **named species list** is the pool of names a project searches. Lists live in
the `.scdb` file and can be shared across projects. Manage them from the File Hub
overflow → **Species lists**, or assign/import one while editing a project.

![Species lists](images/species_lists.png)

The **Species lists** screen shows each list's name, species count, source file
and import date. You can **rename** a list, or **delete** it (soft-delete; if it
is assigned to projects you are warned which).

### 10.1 Single-column import

![Single-column import](images/species_import_single.png)

The simplest source is a plain text file with **one scientific name per line**
(`#` comments and surrounding quotes are ignored). Pick the file, review the
preview, give the list a **name** (pre-filled from the filename), and **Import**.
If a list of that name exists you are warned that importing replaces its species.

### 10.2 Multi-column import (column mapping)

![Column mapping](images/species_import_mapping.png)

A real spreadsheet export — e.g. a Darwin Core CSV/TSV — is imported by **mapping
columns**. PlotData detects the delimiter and, when the file has a header row,
shows a **column-mapping panel**:

- **Scientific name** — required (best-guessed from the headers, falls back to the
  first column).
- **Common name**, **Family**, **Establishment means** (origin), **Weed category**
  — each optional, chosen from a header dropdown with a leading "(none)".

The preview and species count update live as you change the mapping. These extra
columns power the [recall sheet](#6-the-scientific-name-recall-sheet) and appear
on Record Detail.

> **A single-column file skips this panel** and imports exactly as in §10.1 — so
> column mapping is invisible unless your file actually has multiple columns. If
> you expected the mapping panel and did not get it, your file has only one
> column (or no header row).

**"Only import matching rows" (include filter):** an Atlas of Living Australia
download contains *every* kingdom, so an unfiltered import would pull in animals
and fungi. Optionally pick a **filter column** and **value** to keep only matching
rows (case-insensitive). When the file has a **kingdom** column it is **pre-filled
to `Plantae`** for you — clear it, or change it (e.g. `phylum = Tracheophyta` for
vascular plants only). A *"X of N rows kept"* note shows while the filter is
active.

Imports are robust: odd characters, quotes, commas and bad bytes are stored
verbatim and can never corrupt the file.

---

## 11. Reusable schemes & vocabularies

### 11.1 Field sets (reusable custom-field schemes)

![Field sets](images/field_sets.png)

A **field set** is a named group of custom fields (e.g. Braun-Blanquet
cover-abundance, BAM) assigned to a project so every plant is recorded against the
same fields. Build a set by hand, or **import** one from a JSON **lookup file** in
`Internal storage/plotdata/lookups/` (app-bar **Import from JSON**). Each field has
a label, a type (text / integer / double / combo), an optional **default value**,
and, for combos, a list of suggested values.

- **Edit a field** by tapping (or long-pressing) it. You can change the label,
  type, options, default and mandatory flag; values already recorded against the
  field are preserved.
- **Default value** pre-fills the field on **new** records only — handy for a
  value you enter most of the time (e.g. a trace cover-abundance such as `0.01`
  for a negligible seedling, which also satisfies a mandatory field with no
  typing). It never changes existing records; override it whenever the real value
  differs.
- **Importing onto an existing name** offers **Replace** (in place — projects stay
  linked and existing values survive) or **Rename** (import as a new set).
- **Export to JSON** (a set's long-press menu) writes the set back to the lookups
  folder so it can be reused in another file.

### 11.2 Name-confidence options

![Name-confidence options](images/name_confidence_options.png)

The **Name confidence** vocabulary used on Record Detail is yours to manage (File
Hub overflow → **Name-confidence options** — works with no file open, as the list
is app-wide). Drag to reorder, add or remove options, and **Import** / **Export**
the list as JSON in the lookups folder. Defaults: Field ID, Genus, Family, Poor
condition, National Herbarium. **Working name** is always offered regardless of
your edits — it drives the red-row photo recall and can never be removed by
mistake.

---

## 12. Working alongside SMASH / FieldMaps

Neither SMASH nor FieldMaps can launch other apps, so on Android:

- **Split-screen** — run SMASH/FieldMaps and PlotData side by side.
- **Persistent notification** — while a file is open, PlotData posts a
  notification showing the current project and site; tap it to jump back into the
  app after switching away.

---

## 13. Housekeeping & troubleshooting (About screen)

![About](images/about.png)

About (File Hub overflow → **About**) shows the app version and schema version,
the open file, and:

- **Storage access** — whether files save to the USB-visible
  `plotdata/projects` folder; tap to grant if not.
- **Compact database** — reclaims space left by re-imported lists and edits.
  Soft-deleted records are kept and stay recoverable.
- **Crash log** — recent errors, with copy-to-clipboard for reporting.
- **Licence / Disclaimer** — MIT licence; free software, no warranty, keep
  backups.

PlotData also **tidies the database automatically** whenever it leaves the
foreground — including a swipe off the recent-apps list. It folds SQLite's working
files back into the `.scdb`, so the file on disk is always complete and safe to
copy off the device; there is no "quit" step to remember.

### Common messages

| Message                                           | Meaning / fix                                                                         |
| ------------------------------------------------- | ------------------------------------------------------------------------------------- |
| *Incompatible version*                            | The file's schema is too old/new — re-prepare it.                                     |
| *This file contains no species list*              | Import a species list before recording ([§10](#10-species-lists-import--management)). |
| *This site number already exists in this project* | Use a different number, or tap a session chip.                                        |
| *Could not save — device storage may be full*     | Free up space; details can be copied.                                                 |

---

## 14. A typical field workflow

1. **Prepare** — open or create a file; import a species list; (optionally) assign
   a field set; create a project.
2. **At each plot** — create a site (number + date + surveyor), then record each
   plant in Mode A or Mode B. Add photos and notes where useful; flag uncertain
   plants as *working names*.
3. **Cross-check** — use the full-screen display and the recall sheet as needed.
4. **Export** — from the project's Sites screen, share a **progress** export to
   back up, or a **final** export (with species report) when the survey is done.
5. **Keep a copy off the device.**
