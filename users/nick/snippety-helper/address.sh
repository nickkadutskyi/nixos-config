#!/bin/bash
CACHE_FILE=$TMPDIR"address_cache"
# CACHE_TIMEOUT=600  # 10 minutes in seconds
# CACHE_TIMEOUT=1800  # 30 minutes in seconds
CACHE_TIMEOUT=3600  # 60 minutes in seconds

# Function to check if cache is valid
is_cache_valid() {
    if [ ! -f "$CACHE_FILE" ]; then
        return 1
    fi
    
    # Get file modification time
    local file_time=$(stat -f %m "$CACHE_FILE")
    local current_time=$(date +%s)
    local age=$((current_time - file_time))
    
    # Return 0 (true) if cache is valid, 1 (false) if expired
    [ $age -lt $CACHE_TIMEOUT ]
}

# Function to get and cache address
get_and_cache_address() {
    /usr/bin/shortcuts run "Get Address" -i "no clipboard" | tee "$CACHE_FILE"
}

command -v tee >/dev/null 2>&1 || { echo >&2 "tee is missing.  Aborting."; exit 1; }
command -v /usr/bin/shortcuts >/dev/null 2>&1 || { echo >&2 "Shortcuts.app binary is missing.  Aborting."; exit 1; }

# Main logic
if is_cache_valid; then
    # Use cached address
    cat "$CACHE_FILE"
else
    # Get fresh address and cache it
    get_and_cache_address
fi
