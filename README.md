# CLA Assistant Scraper

## Why This Tool Exists

[cla-assistant.io](https://cla-assistant.io) does not provide a way to transfer CLA (Contributor License Agreement) signer lists from one repository owner to another. When a previous owner leaves a company or organization, there is no mechanism to onboard a new owner to the CLA assistant while retaining access to the existing list of contributors who have signed the CLA.

This script was created to solve that problem by scraping CLA signer information directly from GitHub pull request history, allowing organizations to reconstruct their CLA signer list when ownership transitions are not possible through the official cla-assistant.io interface.

## Features

- Scans all merged pull requests in a GitHub repository
- Identifies unique contributors with their first PR (CLA signature date)
- Paginates through large repositories (up to 20,000 PRs)
- Filters out bots (dependabot, [bot] accounts)
- Outputs a formatted list with:
  - GitHub username
  - First PR number (when CLA was signed)
  - Date of first merged PR
  - PR title for context
- Color-coded terminal output with progress indicators

## Requirements

- [GitHub CLI](https://cli.github.com/) (`gh`) - authenticated
- `jq` - JSON processor
- Bash shell

## Installation

```bash
git clone https://github.com/satkunas/cla-assistant-scraper.git
cd cla-assistant-scraper
chmod +x pull.sh
```

## Usage

1. Edit `pull.sh` and set your repository:
   ```bash
   REPO="your-org/your-repo"
   ```

2. Ensure you're authenticated with GitHub CLI:
   ```bash
   gh auth login
   ```

3. Run the script:
   ```bash
   ./pull.sh
   ```

## Output

The script generates `cla_signers.txt` with pipe-delimited records:

```
username|#PR_NUMBER|YYYY-MM-DDTHH:MM:SSZ|PR Title
```

Example output:
```
CONTRIBUTOR               CLA_SIGNED   PR#      FIRST_PR_TITLE
-------------------------  ------------ -------- --------------------------------------------
johndoe                   2023-01-15   #42      Add new feature for authentication
janedoe                   2023-02-20   #58      Fix bug in user registration
```

## How It Works

1. Uses the GitHub API to fetch all closed PRs with pagination
2. Filters for merged PRs only (those with `merged_at` timestamp)
3. Extracts author information from each PR
4. Deduplicates by username, keeping the earliest PR date
5. Sorts by CLA signature date (merge date of first PR)

## Limitations

- Assumes that a merged PR indicates CLA was signed (standard cla-assistant workflow)
- Cannot retrieve the actual CLA document signature, only infers signing from PR merge history
- Rate limited by GitHub API (the script handles pagination automatically)

## License

MIT
