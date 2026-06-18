# PlotData — User Manual

**Version:** 0.1.0  
**Platform:** Android  
**Last updated:** 2026-06-08

---

## Overview

PlotData (SMASH Companion Mobile) is an Android app for recording plant species observations within survey plots in the field. It works alongside SMASH Digital Mapper or ArcGIS FieldMaps, which capture the spatial plot data. PlotData captures the species-level data that those tools cannot.

The app stores all data in a `.scdb` file (a SQLite database). This file is prepared on the desktop before fieldwork and transferred back to the desktop afterwards for merging and export.

---

## Before You Start

### Prerequisites

You need a prepared `.scdb` file before PlotData can do anything useful.

A `.scdb` file is created by SMASH Companion Desktop and must contain:
- A species list (at least one species)
- At least one project definition (or you can create projects on the device)
- Custom field definitions (if any)

Transfer the `.scdb` file to your Android device via USB before going into the field.

If you open a `.scdb` file that fails validation (wrong schema version, no species list), the app shows an error dialog describing the problem. You cannot proceed without a valid file.

---

## Screen-by-Screen Guide

### 1. Home Screen

**What you see:**
- "PlotData" title and version number (v0.1.0)
- **Open .scdb file** button (centre of screen)
- **Recent Files** list (bottom of screen) — up to 5 files, showing filename and last-opened date
- **View crash log** link (bottom)

**Opening a file:**
1. Tap **Open .scdb file** to launch the system file picker.
2. Navigate to your `.scdb` file and select it.
3. If the file passes validation, you are taken directly to the Projects screen.
4. If validation fails, an error dialog explains the problem.

**Opening a recent file:**
- Tap any file in the Recent Files list. The app opens it immediately if it still exists.
- If the file has been moved or deleted, a snackbar appears and the entry is removed from the list.

**Viewing the crash log:**
- Tap **View crash log** at the bottom of the screen.
- Shows the last 50 lines of the internal error log.
- Use **Copy all** to copy the log to the clipboard for reporting.

---

### 2. Projects Screen

**What you see:**
- App bar showing "Projects" and the `.scdb` filename below it
- A list of projects in the open file, each showing:
  - Project name
  - Plot source system (SMASH / FieldMaps / Other)
  - Source filename (if set)
  - Plot count and plant record count
- A **+** floating action button (bottom right)

**Selecting a project:**
- Tap a project row to select it and go to its Sites screen.

**Creating a new project:**
- Tap the **+** button. This opens the New Project screen.

**Editing or deleting a project:**
- **Long-press** a project row to see a bottom sheet with **Edit** and **Delete** options.
- Delete shows a confirmation dialog stating how many plots and plant records will be permanently removed.

> Note: If the `.scdb` was prepared on the desktop, it will already contain one project. You can add more on the device.

---

### 3. New / Edit Project Screen

**Fields:**

| Field | Required | Notes |
|---|---|---|
| Project name | Yes | e.g. "Eugowra Vegetation 2024" |
| Plot source system | Yes | Choose SMASH, FieldMaps, or Other |
| Source filename | No | The expected `.gpap` or source file — used for desktop merge verification |
| Notes | No | Any free-text notes about the project |

**Saving:**
- Tap **Save** in the app bar or the **Save** button at the bottom.
- The Save button is disabled until Project name is non-empty.
- After saving a new project, you are taken directly to its Sites screen.

---

### 4. Sites Screen

**What you see:**
- App bar showing the project name
- A search/filter field at the top of the list
- A scrollable list of sites for the selected project, each showing:
  - Site number
  - Survey date (if set)
  - Surveyor name (if set)
  - Plant record count
- A **+** floating action button

**Selecting a site:**
- Tap a site row to open it for species entry (Site Detail screen).

**Searching:**
- Type in the search field to filter sites by site number.
- Tap the **×** in the search field to clear the filter.

**Creating a new site:**
- Tap the **+** button.

**Editing or deleting a site:**
- **Long-press** a site row to see **Edit** and **Delete** options.
- Delete shows a confirmation dialog stating how many plant records will be removed.

---

### 5. New / Edit Site Screen

**Fields:**

| Field | Required | Notes |
|---|---|---|
| Site number | Yes | e.g. "EUG-042". Text is auto-capitalised. Must be unique within this project. |
| Surveyor | No | Pre-filled from the last name you entered. |
| Survey date | No | Tap the date field to open a date picker. Defaults to today. |
| Notes | No | Free text. |

**Session site chips:**
- If you have already entered other site numbers during this session, they appear as chips above the Site Number field.
- Tapping a chip copies that site number into the Site Number field (useful if you are re-entering a site from a different project that has the same number).

**Saving:**
- Tap **Save** in the app bar or the **Save** button at the bottom.
- If the site number already exists in this project, an inline error message appears below the field: "This site number already exists in this project." The save is blocked until you change the number.
- The same site number can exist in a different project — this is not an error.
- After saving, you are taken directly to the Site Detail screen for the new site.

---

### 6. Site Detail Screen — Main Recording Screen

This is where you spend most of your time in the field. It has three zones:

**App bar (always visible):**
- Site number (large) and project name (small, grey) as the title
- Record count ("N records") at the right
- Fullscreen icon — launches the Site Display screen
- Settings icon — toggles the species entry mode

**Species entry widget (always visible below the app bar):**
- The active input for recording a new plant species observation.
- Two modes available (see below). Toggled via the settings icon.

**Plant records list (scrollable):**
- All species recorded so far for this site, newest at the top.
- Each row shows the species full name, notes (if any), and the time it was recorded (HH:MM).
- A **delete (bin) icon** on the right of each row deletes that record after a confirmation prompt.

> **Important:** Tapping a plant record row does nothing — records cannot be viewed or edited in detail in v0.1.0. Only deletion is available from this screen.

**Persistent notification:**
- While you are on the Site Detail screen, a persistent notification appears in the Android notification shade.
- It shows the project name and site number as a reminder, and can be tapped to return to the app.
- The notification is cleared automatically when you leave the Site Detail screen.

---

### 7. Species Entry — Mode A: Two-Dropdown (Genus → Species)

**Best for:** Large species lists where you want to navigate by genus first.

**How it works:**

1. **Genus dropdown** — tap to open. A search box at the top lets you type to filter the list. Genera are sorted with most-used species at the top.
2. Select a genus. The Species dropdown becomes active.
3. **Species dropdown** — shows the species epithet (or the full name for genus-only entries), sorted by frequency of use.
4. Select a species. The full binomial name is displayed in italics as a confirmation.
5. If custom fields are defined (e.g. Coverage, Canopy layer), they appear below the species name.
6. Fill in any custom fields. Fields marked with a red asterisk (\*) are mandatory.
7. Tap **Add record**. The record is saved and the entry widget resets.

**Genus-level identification:** If you can only identify to genus, select the genus then leave the Species dropdown empty (i.e. select the entry that shows the genus name alone, not an epithet). The record is saved with the genus as the full name.

**Switching mode:** Tap the settings icon (top right of the screen) to switch to single-box mode. A snackbar confirms the change.

---

### 8. Species Entry — Mode B: Single-Box Autocomplete

**Best for:** Experienced botanists who know the binomial or a distinctive substring.

**How it works:**

1. **Search box** — type any part of the species name. You can type multiple words (e.g. "euc mac") and all terms must match anywhere in the name (case-insensitive). Results appear as a dropdown list below the search box.
2. There is a 150 ms debounce — the search fires shortly after you stop typing.
3. The list shows up to 15 results, sorted by frequency of use.
4. Tap a result to select it. The search box fills with the full name and the results list hides.
5. If custom fields are defined, they appear below the search box.
6. Fill in any custom fields. Mandatory fields (\*) must be filled.
7. Tap **Add record**. The record is saved and the widget resets.

**Clearing a selection:** Tap the **×** icon in the search box to deselect the species and return to search mode.

**On load / after adding a record:** The search box is blank and the full frequency-sorted list is available for browsing.

---

### 9. Custom Fields

If the desktop operator configured custom fields for the file, they appear in the species entry widget after you select a species.

**Field types you may see:**

| Type | Widget | Keyboard |
|---|---|---|
| Text | Text field | Default keyboard |
| Integer | Text field | Numeric keyboard (whole numbers) |
| Decimal | Text field | Numeric keyboard with decimal point |
| Combo | Dropdown | N/A |

- Mandatory fields have a red asterisk (\*) in their label.
- If you try to add a record with a mandatory field empty, the record is not saved.
- Custom field values are stored alongside the plant record and included in the desktop export.

---

### 10. Site Display Screen

**Purpose:** Shows the site number in the largest possible font for reading from a distance (≥ 3 metres) in full daylight.

**To open:** Tap the fullscreen icon in the top-right of the Site Detail screen.

**What you see:**
- Near-black background
- Project name in small grey text at the top
- Site number filling the screen in bold white text (scaled to fit)

**Behaviour:**
- Screen rotates to landscape and locks.
- Screen brightness is forced to maximum.
- The site number is announced via TalkBack (accessibility).
- **Tap anywhere** to dismiss and return to the Site Detail screen.
- On dismiss, orientation and brightness are restored.

---

### 11. Frequency-Weighted Species Sort

The species list in both entry modes automatically sorts species by how often you have recorded them:

- Species recorded in the **current project** float to the top (local frequency).
- Species recorded in **any project** in the file break ties (global frequency).
- Species never recorded before appear at the bottom, in alphabetical order.

This sort is automatic and transparent — it does not change which species are available, only their order in the list.

---

## Navigation Summary

```
Home
  └── [Open .scdb] → Projects
        ├── [+] → New Project → Sites (for new project)
        ├── [Tap project] → Sites
        │     ├── [+] → New Site → Site Detail
        │     ├── [Tap site] → Site Detail
        │     │     ├── [Fullscreen icon] → Site Display
        │     │     │     └── [Tap anywhere] → back to Site Detail
        │     │     └── [Settings icon] → toggles species entry mode
        │     └── [Long-press site] → Edit / Delete
        └── [Long-press project] → Edit / Delete
```

**Back navigation:** The back arrow in the app bar navigates one level up. The Android back gesture also works.

---

## Known Limitations (v0.1.0)

| Limitation | Details |
|---|---|
| Plant records cannot be edited | Once added, a record can only be deleted. There is no detail screen for viewing or editing individual records. |
| No notes per plant record at entry time | The species entry widget does not have a notes field. Notes can be seen if pre-existing, but cannot be added via the mobile app in this version. |
| Custom field values not shown in list | The plant records list shows the species name and a notes field; custom field values (e.g. coverage) are stored but not displayed in the list. |
| No voice input | The site number field does not have a voice input button. You can use Android's built-in keyboard microphone if available. |
| No in-app file creation | You cannot create a new `.scdb` file on the device. Files must be prepared on the desktop first. |

---

## Error Messages

| Message | Cause | Action |
|---|---|---|
| "File not found: \<name\>" | A recent file has been moved or deleted. | The entry is removed from the recent list. Open the file from its new location. |
| "This file is not compatible with this version of SMASH Companion." | `schema_version` is not 4. | Use the correct file or re-export from the desktop. |
| "This file contains no species list." | `sc_species_list` is empty. | Re-export the field package from the desktop with a species list attached. |
| "This site number already exists in this project." | Duplicate site number within a project. | Use a different site number, or tap a session chip to reuse an existing one. |
| "Could not save. Check device storage." | SQLite write error (often disk full). | Free up device storage. Error details can be copied to clipboard. |
| "Database error — please restart the app" | Unexpected database error while viewing records. | Copy the details and restart. Report via the crash log. |

---

## Workflow Summary

**Before fieldwork (desktop):**
1. Open SMASH Companion Desktop.
2. Create a project, attach a species list, configure custom fields.
3. Export the field package to a `.scdb` file.
4. Transfer the `.scdb` file to the Android device via USB.

**In the field (PlotData mobile):**
1. Open the `.scdb` file from the Home screen.
2. Select or create a project.
3. For each survey plot:
   a. Create a new site (or select an existing one).
   b. Record each plant species using either entry mode.
   c. Use the fullscreen display to show the site number when consulting with SMASH / FieldMaps.
4. Repeat across all sites.

**After fieldwork (desktop):**
1. Transfer the `.scdb` file back to the desktop via USB.
2. Open SMASH Companion Desktop, merge the `.scdb` with the GPAP or FieldMaps export.
3. Review, edit, and export to CSV or HTML report.
