#!/data/data/com.termux/files/usr/bin/bash

OUTPUT_DIR="/sdcard/Download"
TIMESTAMP=$(date +"%Y-%m-%d_%H-%M")
OUTPUT_FILE="$OUTPUT_DIR/installed_apps_${TIMESTAMP}.csv"
MIN_SYS_MB=50

# Parse CLI flags
while getopts "s:h" opt; do
    case "$opt" in
        s)
            if ! [[ "$OPTARG" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
                echo "Error: -s requires a non-negative number in MB (e.g., -s 10 or -s 50)."
                exit 1
            fi
            MIN_SYS_MB="$OPTARG"
            ;;
        h)
            echo "Usage: $(basename "$0") [-s min_system_mb]"
            echo "  -s  Minimum size in MB for System apps (default: 50, use 0 for all)"
            exit 0
            ;;
        *)
            echo "Usage: $(basename "$0") [-s min_system_mb]"
            exit 1
            ;;
    esac
done

# Verify prerequisites
if ! command -v rish &> /dev/null; then
    echo "Error: 'rish' not found. Export it from Shizuku and put it in your PATH."
    exit 1
fi

if ! command -v aapt &> /dev/null; then
    echo "Error: 'aapt' not found. Install it with: pkg install aapt"
    exit 1
fi

if [ ! -d "$OUTPUT_DIR" ]; then
    echo "Error: Cannot access $OUTPUT_DIR. Run 'termux-setup-storage' first."
    exit 1
fi

echo "Gathering package data via Shizuku (System app cutoff: ${MIN_SYS_MB} MB)..."

# Gather APK paths, system package list, and storage stats via Shizuku
RAW_DATA=$(rish -c '
    pm list packages -f | sed "s/^package://" | while IFS= read -r line; do
        pkg="${line##*=}"
        apk_path="${line%=*}"
        echo "APK|$pkg|$apk_path"
    done
    pm list packages -s | sed "s/^package:/SYS|/"
    dumpsys diskstats | grep -E "Package Names:|App Sizes:|App Data Sizes:|Cache Sizes:"
' | tr -d '\r')

# Parse, tag System vs User, filter System apps below MIN_SYS_MB, and sort largest to smallest
SORTED_APPS=$(echo "$RAW_DATA" | awk -F'|' -v min_sys_mb="$MIN_SYS_MB" '
BEGIN {
    OFS = "\t"
    min_sys_bytes = min_sys_mb * 1048576
}
$1 == "APK" { apk_map[$2] = $3; next }
$1 == "SYS" { sys_map[$2] = 1; next }
/^Package Names:/ {
    sub(/^Package Names:[[:space:]]*\[/, ""); sub(/\][[:space:]]*$/, "")
    n = split($0, pkgs, /[[:space:]]*,[[:space:]]*/)
    for (i=1; i<=n; i++) {
        gsub(/"/, "", pkgs[i])
        pkg_list[i] = pkgs[i]
    }
}
/^App Sizes:/ {
    sub(/^App Sizes:[[:space:]]*\[/, ""); sub(/\][[:space:]]*$/, "")
    split($0, app_sz, /[[:space:]]*,[[:space:]]*/)
}
/^App Data Sizes:/ {
    sub(/^App Data Sizes:[[:space:]]*\[/, ""); sub(/\][[:space:]]*$/, "")
    split($0, data_sz, /[[:space:]]*,[[:space:]]*/)
}
/^Cache Sizes:/ {
    sub(/^Cache Sizes:[[:space:]]*\[/, ""); sub(/\][[:space:]]*$/, "")
    split($0, cache_sz, /[[:space:]]*,[[:space:]]*/)
}
END {
    for (i=1; i<=n; i++) {
        p = pkg_list[i]
        if (p == "") continue
        total_bytes = app_sz[i] + data_sz[i] + cache_sz[i]
        if (total_bytes <= 0) continue

        is_sys = (sys_map[p] == 1)
        if (is_sys && total_bytes < min_sys_bytes) continue

        app_type = is_sys ? "System" : "User"
        print p, total_bytes, app_type, apk_map[p]
    }
}' | sort -t$'\t' -k2 -nr)

# Count filtered packages for progress tracking
TOTAL=$(echo "$SORTED_APPS" | grep -c .)
CURRENT=0

# Write CSV header
echo "App Name,Package ID,Type,Total Size" > "$OUTPUT_FILE"

# Temp file path for restricted APKs read via Shizuku
TMP_APK="$TMPDIR/temp_inspect.apk"

# Loop through sorted apps, show progress, and write to CSV
while IFS=$'\t' read -r pkg bytes app_type apk_path; do
    [ -z "$pkg" ] && continue
    CURRENT=$((CURRENT + 1))

    # Print live progress on a single updating line
    printf "\r\033[K[%d/%d] Processing: %s" "$CURRENT" "$TOTAL" "$pkg"

    # Format total bytes into human-readable size
    hr_size=$(awk -v b="$bytes" 'BEGIN {
        if (b >= 1073741824) printf "%.2f GB", b/1073741824;
        else if (b >= 1048576) printf "%.2f MB", b/1048576;
        else if (b >= 1024) printf "%.2f KB", b/1024;
        else printf "%d B", b;
    }')

    # Extract human-readable app name
    app_name=""
    if [ -n "$apk_path" ]; then
        if [ -r "$apk_path" ]; then
            # Direct read (fast)
            app_name=$(aapt dump badging "$apk_path" 2>/dev/null | awk -F"'" '/application-label:/{print $2; exit}')
        else
            # Fallback: copy restricted APK via Shizuku so aapt can inspect it
            if rish -c "cat \"$apk_path\"" > "$TMP_APK" 2>/dev/null && [ -s "$TMP_APK" ]; then
                app_name=$(aapt dump badging "$TMP_APK" 2>/dev/null | awk -F"'" '/application-label:/{print $2; exit}')
            fi
            rm -f "$TMP_APK"
        fi
    fi
    [ -z "$app_name" ] && app_name="[No Label]"

    # Strip newlines and escape quotes for valid single-line CSV
    app_name=$(echo "$app_name" | tr -d '\r\n')
    safe_app_name="${app_name//\"/\"\"}"

    printf "\"%s\",\"%s\",\"%s\",\"%s\"\n" "$safe_app_name" "$pkg" "$app_type" "$hr_size" >> "$OUTPUT_FILE"
done <<< "$SORTED_APPS"

echo ""
echo "Done! Saved $TOTAL apps to $OUTPUT_FILE"

# Send Android notification via Termux:API
if command -v termux-notification &> /dev/null; then
    termux-notification \
        --title "Package Listing Completed" \
        --content "Saved $TOTAL apps to Download/$(basename "$OUTPUT_FILE")"
fi

# Speak completion message via Termux:API
if command -v termux-tts-speak &> /dev/null; then
    termux-tts-speak "termux package listing completed"
fi
