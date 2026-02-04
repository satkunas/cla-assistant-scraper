#!/bin/bash

################################################################################
# CLA Signer Scanner
# Scans GitHub PRs to identify users who have signed the CLA via cla-assistant
################################################################################

# ============================================================================
# CONFIGURATION
# ============================================================================

# GitHub repository in format "owner/repo"
REPO="owner/repo"

# Output file for the list of signers
OUTPUT_FILE="cla_signers.txt"

# Temporary files
TEMP_PR_LIST="/tmp/pr_list_$$.txt"
TEMP_RESULTS="/tmp/cla_results_$$.json"

# CLA status check context name (common variations)
CLA_CHECK_CONTEXTS=(
    "license/cla"
    "cla/linuxfoundation"
    "CLA"
    "cla-assistant"
    "cla"
)

# ============================================================================
# COLOR OUTPUT
# ============================================================================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# ============================================================================
# FUNCTIONS
# ============================================================================

print_header() {
    echo -e "${BLUE}================================${NC}"
    echo -e "${BLUE}$1${NC}"
    echo -e "${BLUE}================================${NC}"
}

print_success() {
    echo -e "${GREEN}✓${NC} $1"
}

print_error() {
    echo -e "${RED}✗${NC} $1"
}

print_info() {
    echo -e "${YELLOW}ℹ${NC} $1"
}

check_dependencies() {
    print_header "Checking Dependencies"
    
    if ! command -v gh &> /dev/null; then
        print_error "GitHub CLI (gh) is not installed"
        echo "Please install it from: https://cli.github.com/"
        exit 1
    fi
    print_success "GitHub CLI found"
    
    if ! command -v jq &> /dev/null; then
        print_error "jq is not installed"
        echo "Please install jq for JSON parsing"
        exit 1
    fi
    print_success "jq found"
    
    # Check if authenticated
    if ! gh auth status &> /dev/null; then
        print_error "Not authenticated with GitHub CLI"
        echo "Please run: gh auth login"
        exit 1
    fi
    print_success "GitHub authentication OK"
    echo
}

validate_repo() {
    print_header "Validating Repository"
    print_info "Checking repository: $REPO"
    
    if ! gh repo view "$REPO" &> /dev/null; then
        print_error "Cannot access repository: $REPO"
        echo "Please check the repository name and your permissions"
        exit 1
    fi
    print_success "Repository accessible"
    echo
}

fetch_pull_requests() {
    print_header "Fetching Pull Requests"
    print_info "This may take a while for repositories with many PRs..."
    
    # Fetch all PRs (both open and closed)
    gh pr list --repo "$REPO" --state all --limit 1000 --json number,author,state > "$TEMP_RESULTS"
    
    local pr_count=$(jq length "$TEMP_RESULTS")
    print_success "Found $pr_count pull requests"
    echo
}

check_pr_cla_status() {
    local pr_number=$1
    local author=$2

    # Get status check rollup from PR (includes CLA checks)
    local rollup=$(gh pr view "$pr_number" --repo "$REPO" --json statusCheckRollup 2>/dev/null)

    # Check if any CLA context passed (case-insensitive state check)
    for context in "${CLA_CHECK_CONTEXTS[@]}"; do
        local status=$(echo "$rollup" | jq -r ".statusCheckRollup[] | select(.context == \"$context\") | .state" 2>/dev/null)
        if [ "$status" = "SUCCESS" ] || [ "$status" = "success" ]; then
            echo "signed"
            return 0
        fi
    done

    # Also check with regex for any cla-related context
    local cla_status=$(echo "$rollup" | jq -r '.statusCheckRollup[] | select(.context != null) | select(.context | test("cla"; "i")) | .state' 2>/dev/null | head -1)
    if [ "$cla_status" = "SUCCESS" ] || [ "$cla_status" = "success" ]; then
        echo "signed"
        return 0
    fi

    echo "unknown"
    return 1
}

scan_for_signers() {
    print_header "Scanning PRs for CLA Signatures"
    
    local total=$(jq length "$TEMP_RESULTS")
    local current=0
    local signed_users=()
    
    declare -A user_map  # Associative array to track unique users
    
    jq -c '.[]' "$TEMP_RESULTS" | while read -r pr; do
        current=$((current + 1))
        
        local pr_number=$(echo "$pr" | jq -r '.number')
        local author=$(echo "$pr" | jq -r '.author.login')
        
        # Skip bots
        if [[ "$author" == *"[bot]"* ]] || [[ "$author" == "dependabot" ]]; then
            continue
        fi
        
        # Progress indicator
        if [ $((current % 10)) -eq 0 ]; then
            print_info "Progress: $current/$total PRs scanned..."
        fi
        
        # Check CLA status
        local status=$(check_pr_cla_status "$pr_number" "$author")
        
        if [ "$status" = "signed" ]; then
            # Only add if not already in the list
            if [ -z "${user_map[$author]}" ]; then
                user_map[$author]=1
                echo "$author" >> "$OUTPUT_FILE.temp"
                print_success "PR #$pr_number: $author ✓ signed"
            fi
        fi
    done
    
    echo
}

scan_open_prs_for_cla() {
    print_header "Scanning Open PRs for CLA Status"
    print_info "Open PRs retain status check data..."

    # Fetch open PRs specifically
    gh pr list --repo "$REPO" --state open --limit 500 --json number,author 2>/dev/null | \
        jq -c '.[]' | while read -r pr; do

        local pr_number=$(echo "$pr" | jq -r '.number')
        local author=$(echo "$pr" | jq -r '.author.login')

        # Skip bots
        if [[ "$author" == *"[bot]"* ]] || [[ "$author" == "dependabot" ]]; then
            continue
        fi

        # Check CLA status
        local cla_state=$(gh pr view "$pr_number" --repo "$REPO" --json statusCheckRollup 2>/dev/null | \
            jq -r '.statusCheckRollup[] | select(.context != null) | select(.context | test("cla"; "i")) | .state' 2>/dev/null | head -1)

        if [ "$cla_state" = "SUCCESS" ] || [ "$cla_state" = "success" ]; then
            echo "$author" >> "$OUTPUT_FILE.temp"
            print_success "Open PR #$pr_number: $author has signed CLA"
        fi
    done

    echo
}

scan_merged_pr_authors() {
    print_header "Scanning ALL Merged PRs for CLA Signers"
    print_info "Fetching ALL merged PRs (this may take a while)..."

    local page=1
    local per_page=100
    local total_prs=0

    while true; do
        print_info "Fetching page $page..."

        # Use GitHub API to paginate through all merged PRs
        local result=$(gh api "/repos/$REPO/pulls?state=closed&per_page=$per_page&page=$page" 2>/dev/null)

        # Check if we got any results
        local count=$(echo "$result" | jq 'length')
        if [ "$count" -eq 0 ]; then
            break
        fi

        # Process each PR
        echo "$result" | jq -c '.[] | select(.merged_at != null)' | while read -r pr; do
            local author=$(echo "$pr" | jq -r '.user.login')
            local pr_number=$(echo "$pr" | jq -r '.number')
            local merged_at=$(echo "$pr" | jq -r '.merged_at')
            local title=$(echo "$pr" | jq -r '.title' | cut -c1-60)

            # Skip bots
            if [[ -z "$author" ]] || [[ "$author" == *"[bot]"* ]] || [[ "$author" == "dependabot" ]] || [[ "$author" == "null" ]]; then
                continue
            fi

            # Format: username|PR#|date|title
            echo "${author}|#${pr_number}|${merged_at}|${title}" >> "$OUTPUT_FILE.temp"
        done

        total_prs=$((total_prs + count))
        page=$((page + 1))

        # Safety limit
        if [ "$page" -gt 200 ]; then
            print_info "Reached page limit (200 pages)"
            break
        fi
    done

    local unique_count=$(cat "$OUTPUT_FILE.temp" 2>/dev/null | cut -d'|' -f1 | sort -u | wc -l)
    print_success "Scanned $total_prs PRs, found $unique_count unique authors"
    echo
}

scan_cla_bot_comments() {
    print_header "Scanning for CLA Bot Confirmations"
    print_info "Looking for explicit CLA signature confirmations..."

    # Search for PRs with CLA-related comments
    gh search issues --repo "$REPO" "CLA in:comments" --json number --limit 200 2>/dev/null | \
        jq -r '.[].number' | while read -r pr_number; do

        # Get comments and look for CLA confirmations
        gh pr view "$pr_number" --repo "$REPO" --json comments,author 2>/dev/null | \
            jq -r '
                .author.login as $pr_author |
                .comments[] |
                select(.body | test("cla|signed|contributor"; "i")) |
                select(.author.login | test("cla|bot|assistant"; "i")) |
                .body
            ' 2>/dev/null | while read -r line; do
                # Extract usernames mentioned as having signed
                echo "$line" | grep -oP '(?<=@)[a-zA-Z0-9_-]+' | while read -r username; do
                    if [ -n "$username" ]; then
                        echo "$username" >> "$OUTPUT_FILE.temp"
                    fi
                done
            done

        # Also get the PR author if CLA passed
        local cla_state=$(gh pr view "$pr_number" --repo "$REPO" --json statusCheckRollup 2>/dev/null | \
            jq -r '.statusCheckRollup[] | select(.context != null) | select(.context | test("cla"; "i")) | .state' 2>/dev/null | head -1)

        if [ "$cla_state" = "SUCCESS" ] || [ "$cla_state" = "success" ]; then
            local author=$(gh pr view "$pr_number" --repo "$REPO" --json author --jq '.author.login' 2>/dev/null)
            if [ -n "$author" ]; then
                echo "$author" >> "$OUTPUT_FILE.temp"
            fi
        fi
    done

    echo
}

compile_results() {
    print_header "Compiling Results"

    if [ -f "$OUTPUT_FILE.temp" ]; then
        # Sort by date (oldest first) and keep only FIRST PR per user (when they signed CLA)
        sort -t'|' -k3 "$OUTPUT_FILE.temp" | awk -F'|' '!seen[$1]++' > "$OUTPUT_FILE"
        rm "$OUTPUT_FILE.temp"

        local unique_count=$(wc -l < "$OUTPUT_FILE")
        print_success "Found $unique_count unique CLA signers"
    else
        print_error "No CLA signers found"
        touch "$OUTPUT_FILE"
    fi

    echo
}

cleanup() {
    rm -f "$TEMP_PR_LIST" "$TEMP_RESULTS" "$OUTPUT_FILE.temp"
}

display_summary() {
    print_header "CLA Signature Dates"

    if [ -f "$OUTPUT_FILE" ] && [ -s "$OUTPUT_FILE" ]; then
        echo ""
        printf "%-25s %-12s %-8s %s\n" "CONTRIBUTOR" "CLA_SIGNED" "PR#" "FIRST_PR_TITLE"
        printf "%-25s %-12s %-8s %s\n" "-------------------------" "------------" "--------" "--------------------------------------------"

        # Sort by CLA date for display
        sort -t'|' -k3 "$OUTPUT_FILE" | while IFS='|' read -r user pr date title; do
            short_date="${date:0:10}"
            printf "%-25s %-12s %-8s %s\n" "$user" "$short_date" "$pr" "$title"
        done

        echo ""
        echo "=========================================="
        echo "Total CLA signers: $(wc -l < "$OUTPUT_FILE")"
        echo "=========================================="
        echo "Output saved to: $OUTPUT_FILE"
    fi
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================

main() {
    print_header "CLA Signer Scanner for $REPO"
    echo
    
    # Check if repo is configured
    if [ "$REPO" = "owner/repository" ]; then
        print_error "Please configure the REPO variable in the script"
        echo "Edit the script and set: REPO=\"your-org/your-repo\""
        exit 1
    fi
    
    check_dependencies
    validate_repo
    scan_merged_pr_authors
    # scan_open_prs_for_cla  # Slow and all have PENDING status
    # scan_cla_bot_comments  # Slow and no bot comments found
    compile_results
    display_summary
    cleanup
    
    print_success "Scan complete!"
}

# Run the script
main
