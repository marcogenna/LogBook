# Adding an airline / app import format

LogBook imports any CSV export through a **column-mapping** step. For known
exports, a **mapping preset** auto-detects the format and fills the mapping so
pilots don't have to map columns by hand.

Adding a preset is **data only — no code**. You edit one JSON file.

## 1. Get the header row

Open the export (CSV/TSV) and copy the **first line** — the column names.
Never commit real personal flight data; only header names are needed.

## 2. Add a preset

Edit [`LogBook/Resources/mapping_presets.json`](../LogBook/Resources/mapping_presets.json)
and add an object to the array:

```json
{
  "id": "ryanair-crewdock",
  "airline": "Ryanair",
  "source": "CrewDock CSV",
  "delimiter": ";",
  "headerMatch": ["Flt", "Dep", "Arr", "Block"],
  "mapping": {
    "date": "Date",
    "departurePlace": "Dep",
    "arrivalPlace": "Arr",
    "aircraftType": "Type",
    "aircraftRegistration": "Reg",
    "totalFlightTime": "Block",
    "picName": "Commander"
  },
  "notes": "Community-maintained."
}
```

- **`id`** — unique kebab-case id.
- **`headerMatch`** — a list of header names that together uniquely identify this
  export. Auto-detection triggers only when **all** are present (case-insensitive).
  Pick a distinctive combination so it doesn't match other formats by accident.
- **`mapping`** — maps a **LogBook field** (the key) to a **CSV header name**
  (the value). Headers are matched case-insensitively.
- **`delimiter`** — optional; usually omit (auto-detected).

## 3. Valid LogBook field keys

```
date                       departureTime        arrivalTime
departurePlace             arrivalPlace
aircraftType               aircraftRegistration
totalFlightTime            picName              remarks
dayLandings                nightLandings
nightTime                  ifrTime
picTime                    coPilotTime          dualTime        instructorTime
seSinglePilotTime          meSinglePilotTime    multiPilotTime
fstdTime
```

Required for a row to import: **`date`**, **`aircraftType`**, **`totalFlightTime`**.
Everything else is optional. Times accept `hh:mm`, `1.5` or `1,5`.

## 4. Test it

Build and run, then **File → Import Logbook…**, pick a sample file: your preset
should appear under **Known format** and (if `headerMatch` fits) be auto-selected.

## 5. Open a PR

One preset per PR is ideal. If you only have a sample and can't code, open an
[airline format issue](https://github.com/marcogenna/LogBook/issues/new?template=airline_format_request.yml)
with the header row and we'll add it.
