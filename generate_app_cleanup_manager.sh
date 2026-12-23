#!/data/data/com.termux/files/usr/bin/bash

set -e

DOWNLOAD_DIR="/sdcard/Download"
OUTPUT_HTML="$DOWNLOAD_DIR/app_cleanup_manager.html"
CAT_FILE=""
CSV_FILE=""

usage() {
    echo "Usage: $(basename "$0") [-c installed_apps.csv] [-m categories.txt] [-o output.html]"
    echo "  -c  Path to installed_apps_<timestamp>.csv (default: latest in $DOWNLOAD_DIR)"
    echo "  -m  Path to categories.txt (default: $DOWNLOAD_DIR/categories.txt or ./categories.txt)"
    echo "  -o  Output HTML path (default: $OUTPUT_HTML)"
    exit 1
}

while getopts "c:m:o:h" opt; do
    case "$opt" in
        c) CSV_FILE="$OPTARG" ;;
        m) CAT_FILE="$OPTARG" ;;
        o) OUTPUT_HTML="$OPTARG" ;;
        h) usage ;;
        *) usage ;;
    esac
done

# Auto-locate latest installed_apps_*.csv if not explicitly provided
if [ -z "$CSV_FILE" ]; then
    CSV_FILE=$(ls -t "$DOWNLOAD_DIR"/installed_apps_*.csv 2>/dev/null | head -n 1 || true)
    if [ -z "$CSV_FILE" ]; then
        CSV_FILE=$(ls -t ./installed_apps_*.csv 2>/dev/null | head -n 1 || true)
    fi
fi

if [ -z "$CSV_FILE" ] || [ ! -f "$CSV_FILE" ]; then
    echo "Error: Could not find installed_apps_<timestamp>.csv."
    echo "Pass it with -c <path> or place it in $DOWNLOAD_DIR."
    exit 1
fi

# Auto-locate categories.txt if not explicitly provided
if [ -z "$CAT_FILE" ]; then
    if [ -f "$DOWNLOAD_DIR/categories.txt" ]; then
        CAT_FILE="$DOWNLOAD_DIR/categories.txt"
    elif [ -f "./categories.txt" ]; then
        CAT_FILE="./categories.txt"
    fi
fi

if [ -z "$CAT_FILE" ] || [ ! -f "$CAT_FILE" ]; then
    echo "Error: Could not find categories.txt."
    echo "Pass it with -m <path> or save it in $DOWNLOAD_DIR/categories.txt."
    exit 1
fi

if ! command -v python3 &> /dev/null; then
    echo "Error: 'python3' is required. Install it in Termux with: pkg install python"
    exit 1
fi

mkdir -p "$(dirname "$OUTPUT_HTML")"

python3 - "$CSV_FILE" "$CAT_FILE" "$OUTPUT_HTML" << 'PYEOF'
import csv
import html
import os
import re
import sys
from urllib.parse import quote

csv_path, cat_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]

def parse_size_bytes(size_str):
    if not size_str:
        return 0
    m = re.match(r"^\s*([0-9]+(?:\.[0-9]+)?)\s*(B|KB|MB|GB|TB)\s*$", size_str, re.IGNORECASE)
    if not m:
        return 0
    val = float(m.group(1))
    unit = m.group(2).upper()
    mult = {
        "B": 1,
        "KB": 1024,
        "MB": 1024 ** 2,
        "GB": 1024 ** 3,
        "TB": 1024 ** 4,
    }.get(unit, 1)
    return int(val * mult)

# 1. Read grouped categories.txt ("Category: Name" + "+com.pkg") or legacy "Category|com.pkg"
pkg_to_cat = {}
current_cat = None

with open(cat_path, "r", encoding="utf-8-sig", errors="replace") as f:
    for raw_line in f:
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        if line.lower().startswith("category:"):
            cat_name = line.split(":", 1)[1].strip()
            current_cat = cat_name if cat_name else None
        elif line.startswith("+"):
            pkg_id = line[1:].strip()
            if current_cat and pkg_id:
                pkg_to_cat[pkg_id] = current_cat
        elif "|" in line:
            cat_name, pkg_id = line.split("|", 1)
            cat_name = cat_name.strip()
            pkg_id = pkg_id.strip()
            if cat_name and pkg_id:
                pkg_to_cat[pkg_id] = cat_name

# Load CSV rows
apps = []
with open(csv_path, "r", encoding="utf-8-sig", errors="replace", newline="") as f:
    reader = csv.DictReader(f)
    for row in reader:
        app_name = (row.get("App Name") or "").strip()
        pkg_id = (row.get("Package ID") or "").strip()
        app_type = (row.get("Type") or "").strip()
        total_size = (row.get("Total Size") or "").strip()
        if not pkg_id:
            continue
        category = pkg_to_cat.get(pkg_id, "Uncategorized")
        apps.append({
            "name": app_name or "[No Label]",
            "pkg": pkg_id,
            "type": app_type,
            "size": total_size or "0 B",
            "bytes": parse_size_bytes(total_size),
            "category": category,
        })

# Group apps by category
grouped = {}
for app in apps:
    grouped.setdefault(app["category"], []).append(app)

# Pre-calculate category byte sums
cat_byte_sums = {
    cat: sum(a["bytes"] for a in cat_apps)
    for cat, cat_apps in grouped.items()
}

# Sort user categories by total size (largest first); pin System Apps and Uncategorized at the bottom
pinned_bottom = ["system apps", "uncategorized"]
user_categories = sorted(
    [c for c in grouped.keys() if c.lower() not in pinned_bottom],
    key=lambda c: (-cat_byte_sums[c], c.lower())
)
bottom_categories = [
    c for target in pinned_bottom
    for c in grouped.keys()
    if c.lower() == target
]
ordered_categories = user_categories + bottom_categories

# Default sort inside each category: largest app size first, then A-Z
for cat in ordered_categories:
    grouped[cat].sort(key=lambda x: (-x["bytes"], x["name"].lower(), x["pkg"].lower()))

total_apps = len(apps)
csv_basename = os.path.basename(csv_path)

sections_html = []
for idx, cat in enumerate(ordered_categories):
    cat_apps = grouped[cat]
    cat_id = f"cat-{idx}"

    total_cat_bytes = cat_byte_sums[cat]
    total_cat_mb = total_cat_bytes / (1024 ** 2)
    size_prefix = f"[{total_cat_mb:,.1f} MB]"

    rows_html = []
    for app in cat_apps:
        raw_pkg = app["pkg"]
        esc_name = html.escape(app["name"], quote=True)
        esc_pkg = html.escape(raw_pkg, quote=True)
        esc_size = html.escape(app["size"], quote=True)
        fallback_url = quote(f"https://play.google.com/store/apps/details?id={raw_pkg}", safe="")

        # Chromium/Samsung-compatible App Info intent URI
        info_intent_url = (
            f"intent:#Intent;"
            f"action=android.settings.APPLICATION_DETAILS_SETTINGS;"
            f"category=android.intent.category.DEFAULT;"
            f"scheme=package;"
            f"data=package:{esc_pkg};"
            f"S.browser_fallback_url={fallback_url};"
            f"end"
        )

        # Chromium/Samsung-compatible Launch App intent URI
        launch_intent_url = (
            f"intent:#Intent;"
            f"action=android.intent.action.MAIN;"
            f"category=android.intent.category.LAUNCHER;"
            f"package={esc_pkg};"
            f"S.browser_fallback_url={fallback_url};"
            f"end"
        )

        type_badge = (
            f'<span class="badge badge-sys">System</span>'
            if app["type"].lower() == "system"
            else ""
        )
        rows_html.append(f"""
        <div class="app-row" data-pkg="{esc_pkg}" data-name="{esc_name.lower()}" data-bytes="{app['bytes']}">
          <div class="app-info">
            <div class="app-title-line">
              <span class="app-name">{esc_name}</span>
              <span class="badge badge-size">{esc_size}</span>
              {type_badge}
              <span class="badge badge-clicked">Clicked</span>
            </div>
            <div class="app-pkg">{esc_pkg}</div>
          </div>
          <div class="btn-group">
            <a class="btn-launch" href="{launch_intent_url}" data-pkg="{esc_pkg}">Open</a>
            <a class="btn-intent" href="{info_intent_url}" data-pkg="{esc_pkg}">App Info</a>
          </div>
        </div>""")

    sections_html.append(f"""
    <details class="cat-group" id="{cat_id}" data-total="{len(cat_apps)}" data-bytes="{total_cat_bytes}">
      <summary class="cat-header">
        <span class="cat-size-prefix">{html.escape(size_prefix)}</span>
        <span class="cat-title">{html.escape(cat)}</span>
        <span class="cat-count">({len(cat_apps)})</span>
      </summary>
      <div class="cat-body">
        {''.join(rows_html)}
      </div>
    </details>""")

page_html = f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Android App Cleanup Manager</title>
<style>
  :root {{
    --bg: #0f1115;
    --surface: #181b22;
    --surface-2: #222733;
    --border: #2c3240;
    --text: #e6e9ef;
    --muted: #9aa3b2;
    --accent: #4f8cff;
    --accent-hover: #3a76e8;
    --launch-bg: #262d3d;
    --launch-border: #3b4459;
    --success-bg: #163326;
    --success-text: #4ade80;
    --warn-bg: #3b1d22;
    --warn-text: #f87171;
    --sys-bg: #2a2438;
    --sys-text: #c084fc;
  }}
  * {{ box-sizing: border-box; }}
  body {{
    margin: 0;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    background: var(--bg);
    color: var(--text);
    line-height: 1.4;
    padding-bottom: 48px;
  }}
  .sticky-bar {{
    position: sticky;
    top: 0;
    z-index: 100;
    background: rgba(24, 27, 34, 0.96);
    backdrop-filter: blur(8px);
    border-bottom: 1px solid var(--border);
    padding: 10px 14px;
  }}
  .controls-row {{
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 8px;
    max-width: 900px;
    margin: 0 auto;
  }}
  .counter-pill {{
    background: var(--surface-2);
    border: 1px solid var(--border);
    border-radius: 999px;
    padding: 5px 12px;
    font-size: 0.85rem;
    font-weight: 600;
    color: var(--text);
    margin-right: auto;
  }}
  .ctrl-btn {{
    background: var(--surface-2);
    color: var(--text);
    border: 1px solid var(--border);
    border-radius: 8px;
    padding: 6px 10px;
    font-size: 0.82rem;
    font-weight: 600;
    cursor: pointer;
    transition: background 0.15s, border-color 0.15s;
  }}
  .ctrl-btn:active {{ transform: scale(0.98); }}
  .ctrl-btn.active {{
    background: rgba(79, 140, 255, 0.18);
    border-color: var(--accent);
    color: #93c5fd;
  }}
  .ctrl-btn.danger {{
    color: var(--warn-text);
    border-color: rgba(248, 113, 113, 0.35);
  }}
  .search-wrap {{
    max-width: 900px;
    margin: 8px auto 0;
    position: relative;
  }}
  #searchInput {{
    width: 100%;
    background: var(--bg);
    color: var(--text);
    border: 1px solid var(--border);
    border-radius: 8px;
    padding: 8px 34px 8px 12px;
    font-size: 0.92rem;
    outline: none;
  }}
  #searchInput:focus {{ border-color: var(--accent); }}
  #clearSearch {{
    position: absolute;
    right: 8px;
    top: 50%;
    transform: translateY(-50%);
    background: none;
    border: none;
    color: var(--muted);
    font-size: 1.1rem;
    cursor: pointer;
    display: none;
  }}
  .container {{
    max-width: 900px;
    margin: 12px auto 0;
    padding: 0 12px;
  }}
  .meta-note {{
    font-size: 0.78rem;
    color: var(--muted);
    margin-bottom: 10px;
    padding: 0 2px;
  }}
  details.cat-group {{
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: 10px;
    margin-bottom: 10px;
    overflow: hidden;
  }}
  details.cat-group.hidden-cat {{ display: none; }}
  summary.cat-header {{
    list-style: none;
    padding: 12px 14px;
    font-weight: 600;
    font-size: 0.96rem;
    cursor: pointer;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    user-select: none;
    background: var(--surface);
  }}
  summary.cat-header::-webkit-details-marker {{ display: none; }}
  summary.cat-header::before {{
    content: "▸";
    display: inline-block;
    color: var(--muted);
    transition: transform 0.15s ease;
  }}
  details[open] > summary.cat-header::before {{
    transform: rotate(90deg);
  }}
  .cat-size-prefix {{
    font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
    font-size: 0.82rem;
    font-weight: 600;
    color: #93c5fd;
    background: rgba(79, 140, 255, 0.12);
    border: 1px solid rgba(79, 140, 255, 0.28);
    padding: 2px 7px;
    border-radius: 6px;
    white-space: nowrap;
  }}
  .cat-title {{ flex: 1; }}
  .cat-count {{
    color: var(--muted);
    font-size: 0.85rem;
    font-weight: 500;
    white-space: nowrap;
  }}
  .cat-body {{
    border-top: 1px solid var(--border);
  }}
  .app-row {{
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
    padding: 10px 14px;
    border-bottom: 1px solid var(--border);
    transition: opacity 0.15s, background 0.15s;
  }}
  .app-row:last-child {{ border-bottom: none; }}
  .app-row.hidden-row {{ display: none; }}
  .app-row.reviewed {{
    opacity: 0.48;
    background: rgba(255, 255, 255, 0.015);
  }}
  .app-info {{
    min-width: 0;
    flex: 1;
  }}
  .app-title-line {{
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 6px;
  }}
  .app-name {{
    font-weight: 600;
    font-size: 0.93rem;
    word-break: break-word;
  }}
  .app-pkg {{
    font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
    font-size: 0.76rem;
    color: var(--muted);
    margin-top: 2px;
    word-break: break-all;
  }}
  .badge {{
    font-size: 0.72rem;
    font-weight: 600;
    padding: 2px 7px;
    border-radius: 6px;
    white-space: nowrap;
  }}
  .badge-size {{
    background: var(--surface-2);
    color: var(--muted);
    border: 1px solid var(--border);
  }}
  .badge-sys {{
    background: var(--sys-bg);
    color: var(--sys-text);
  }}
  .badge-clicked {{
    display: none;
    background: var(--success-bg);
    color: var(--success-text);
  }}
  .app-row.reviewed .badge-clicked {{
    display: inline-block;
  }}
  .btn-group {{
    display: flex;
    align-items: center;
    gap: 6px;
    flex-shrink: 0;
  }}
  .btn-launch {{
    background: var(--launch-bg);
    color: var(--text);
    border: 1px solid var(--launch-border);
    text-decoration: none;
    font-size: 0.82rem;
    font-weight: 600;
    padding: 6px 10px;
    border-radius: 8px;
    white-space: nowrap;
  }}
  .btn-launch:active {{ transform: scale(0.97); }}
  .btn-intent {{
    background: var(--accent);
    color: #ffffff;
    text-decoration: none;
    font-size: 0.82rem;
    font-weight: 600;
    padding: 7px 11px;
    border-radius: 8px;
    white-space: nowrap;
  }}
  .btn-intent:hover {{ background: var(--accent-hover); }}
  .btn-intent:active {{ transform: scale(0.97); }}
  .empty-msg {{
    text-align: center;
    color: var(--muted);
    padding: 28px 12px;
    display: none;
  }}
</style>
</head>
<body>

<div class="sticky-bar">
  <div class="controls-row">
    <div class="counter-pill" id="clickedCounter">Clicked: 0 / {total_apps}</div>
    <button type="button" class="ctrl-btn" id="toggleHideBtn">Hide Reviewed: OFF</button>
    <button type="button" class="ctrl-btn" id="toggleSortBtn">Sort: Largest</button>
    <button type="button" class="ctrl-btn danger" id="resetBtn">Reset</button>
  </div>
  <div class="search-wrap">
    <input type="text" id="searchInput" placeholder="Search by App Name or Package ID..." autocomplete="off">
    <button type="button" id="clearSearch" aria-label="Clear search">&times;</button>
  </div>
</div>

<div class="container">
  <div class="meta-note">Source: {html.escape(csv_basename)} &bull; {total_apps} packages</div>
  <div id="categoriesContainer">
    {''.join(sections_html)}
  </div>
  <div class="empty-msg" id="emptyMsg">No matching apps found.</div>
</div>

<script>
(function() {{
  const STORAGE_KEY = "app_cleanup_clicked_pkgs_v1";
  const TOTAL_APPS = {total_apps};

  let clickedSet = new Set();
  try {{
    const saved = JSON.parse(localStorage.getItem(STORAGE_KEY) || "[]");
    if (Array.isArray(saved)) clickedSet = new Set(saved);
  }} catch (e) {{}}

  let hideReviewed = false;
  let sortMode = "size"; // "size" | "az"

  const counterEl = document.getElementById("clickedCounter");
  const toggleHideBtn = document.getElementById("toggleHideBtn");
  const toggleSortBtn = document.getElementById("toggleSortBtn");
  const resetBtn = document.getElementById("resetBtn");
  const searchInput = document.getElementById("searchInput");
  const clearSearchBtn = document.getElementById("clearSearch");
  const emptyMsg = document.getElementById("emptyMsg");
  const catGroups = Array.from(document.querySelectorAll("details.cat-group"));
  const allRows = Array.from(document.querySelectorAll(".app-row"));

  function saveState() {{
    try {{
      localStorage.setItem(STORAGE_KEY, JSON.stringify(Array.from(clickedSet)));
    }} catch (e) {{}}
  }}

  function updateCounter() {{
    let count = 0;
    allRows.forEach(row => {{
      if (clickedSet.has(row.dataset.pkg)) count++;
    }});
    counterEl.textContent = `Clicked: ${{count}} / ${{TOTAL_APPS}}`;
  }}

  function applyRowStates() {{
    allRows.forEach(row => {{
      const isReviewed = clickedSet.has(row.dataset.pkg);
      row.classList.toggle("reviewed", isReviewed);
    }});
    updateCounter();
  }}

  function applyFilters() {{
    const query = searchInput.value.trim().toLowerCase();
    clearSearchBtn.style.display = query ? "block" : "none";
    let anyVisible = false;

    catGroups.forEach(group => {{
      const rows = Array.from(group.querySelectorAll(".app-row"));
      let visibleInCat = 0;

      rows.forEach(row => {{
        const pkg = row.dataset.pkg.toLowerCase();
        const name = row.dataset.name;
        const isReviewed = clickedSet.has(row.dataset.pkg);
        const matchesQuery = !query || name.includes(query) || pkg.includes(query);
        const matchesHide = !hideReviewed || !isReviewed;

        if (matchesQuery && matchesHide) {{
          row.classList.remove("hidden-row");
          visibleInCat++;
          anyVisible = true;
        }} else {{
          row.classList.add("hidden-row");
        }}
      }});

      const countSpan = group.querySelector(".cat-count");
      const totalInCat = rows.length;
      countSpan.textContent = (query || hideReviewed)
        ? `(${{visibleInCat}} / ${{totalInCat}})`
        : `(${{totalInCat}})`;

      if (visibleInCat === 0) {{
        group.classList.add("hidden-cat");
      }} else {{
        group.classList.remove("hidden-cat");
        if (query) {{
          group.open = true;
        }}
      }}
    }});

    emptyMsg.style.display = anyVisible ? "none" : "block";
  }}

  function applySorting() {{
    catGroups.forEach(group => {{
      const body = group.querySelector(".cat-body");
      const rows = Array.from(body.querySelectorAll(".app-row"));
      rows.sort((a, b) => {{
        if (sortMode === "size") {{
          const diff = Number(b.dataset.bytes) - Number(a.dataset.bytes);
          if (diff !== 0) return diff;
        }}
        return a.dataset.name.localeCompare(b.dataset.name);
      }});
      rows.forEach(r => body.appendChild(r));
    }});
  }}

  document.addEventListener("click", (e) => {{
    // Only mark as reviewed when "App Info" is clicked; "Open" can be clicked repeatedly without marking
    const infoLink = e.target.closest(".btn-intent");
    if (!infoLink) return;
    const pkg = infoLink.dataset.pkg;
    if (pkg && !clickedSet.has(pkg)) {{
      clickedSet.add(pkg);
      saveState();
      applyRowStates();
      if (hideReviewed) applyFilters();
    }}
  }});

  toggleHideBtn.addEventListener("click", () => {{
    hideReviewed = !hideReviewed;
    toggleHideBtn.textContent = `Hide Reviewed: ${{hideReviewed ? "ON" : "OFF"}}`;
    toggleHideBtn.classList.toggle("active", hideReviewed);
    applyFilters();
  }});

  toggleSortBtn.addEventListener("click", () => {{
    sortMode = sortMode === "size" ? "az" : "size";
    toggleSortBtn.textContent = `Sort: ${{sortMode === "size" ? "Largest" : "A-Z"}}`;
    toggleSortBtn.classList.toggle("active", sortMode === "size");
    applySorting();
  }});

  resetBtn.addEventListener("click", () => {{
    if (!confirm("Reset all clicked/reviewed progress?")) return;
    clickedSet.clear();
    saveState();
    applyRowStates();
    applyFilters();
  }});

  searchInput.addEventListener("input", applyFilters);
  clearSearchBtn.addEventListener("click", () => {{
    searchInput.value = "";
    applyFilters();
    searchInput.focus();
  }});

  applyRowStates();
  applyFilters();
}})();
</script>
</body>
</html>
"""

with open(out_path, "w", encoding="utf-8") as f:
    f.write(page_html)

print(f"Generated {out_path} with {total_apps} apps across {len(ordered_categories)} categories.")
PYEOF
