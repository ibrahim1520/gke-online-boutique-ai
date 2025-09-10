#!/usr/bin/env bash
set -euo pipefail

# --- Config ---
REPO_DIR="/workspaces/gke-online-boutique-ai"  # Update this path
cd "$REPO_DIR"

echo "🔹 Cleaning unnecessary cache and temp files..."

# Remove Cloud Code cache and other large unnecessary files
rm -rf .cache/
rm -rf *.log
rm -rf gke_full_fix_and_check.sh  # optional, sirf example
rm -rf trace_*.log
rm -rf sub_run.log

# Create .gitignore if not exists
if [ ! -f .gitignore ]; then
  touch .gitignore
fi

# Add common patterns to .gitignore
cat <<EOF >> .gitignore
# Ignore cache andlogs
.cache/
*.log
*.zip
EOF

# Stage all changes
git add -A

# Commit changes
git commit -m "🧹 Cleanup unnecessary cache, logs, and temp files"

# Push to GitHub
git push origin main

echo "✅ Cleanup done and changes pushed to GitHub!"


#!/usr/bin/env bash
set -euo pipefail

# --- Config ---
REPO_DIR="/workspaces/gke-online-boutique-ai"  # Update this path
cd "$REPO_DIR"

echo "🔹 Cleaning unnecessary cache and temp files..."

# Remove Cloud Code cache and other large unnecessary files
rm -rf .cache/
rm -rf *.log
rm -rf gke_full_fix_and_check.sh  # optional, sirf example
rm -rf trace_*.log
rm -rf sub_run.log

# Create .gitignore if not exists
if [ ! -f .gitignore ]; then
  touch .gitignore
fi

# Add common patterns to .gitignore
cat <<EOF >> .gitignore
# Ignore cache and logs
.cache/
*.log
*.zip
EOF

# Stage all changes
git add -A

# Commit changes
git commit -m "🧹 Cleanup unnecessary cache, logs, and temp files"

# Push to GitHub
git push origin main

echo "✅ Cleanup done and changes pushed to GitHub!"

