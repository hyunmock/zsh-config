# ~/.zsh/functions/sync_br.zsh

sync_br() {
    # 1. Stop execution if not a git repository
    if ! git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
        echo "Error: Not a git repository."
        return 1
    fi

    # 2. Run git fetch
    echo "⬇️  Fetching all remotes, tags, and pruning..."
    if ! git fetch --all --tags --prune; then
        echo "Error: 'git fetch' failed. Aborting."
        return 1
    fi

    current_branch=$(git rev-parse --abbrev-ref HEAD)
    default_branch=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)
    default_branch=${default_branch#origin/}
    [ -n "$default_branch" ] || default_branch=main

    # 3. If the current branch was merged and deleted on the remote
    #    (its upstream is gone), move to the default branch first so it
    #    can be cleaned up and the final pull does not fail.
    if [ "$(git for-each-ref --format='%(upstream:track)' "refs/heads/$current_branch")" = "[gone]" ]; then
        if [ -n "$(git status --porcelain)" ]; then
            echo "Error: '$current_branch' is gone on the remote but has uncommitted changes. Aborting."
            return 1
        fi
        echo "↪️  '$current_branch' is gone on the remote. Switching to $default_branch..."
        git switch "$default_branch" || return 1
        current_branch=$default_branch
    fi

    # 4. Get list of remote branches (excluding origin/HEAD)
    remote_branches=$(git branch -r | grep -v '\->' | sed 's/^[ \t]*origin\///')

    # 5. Get list of local branches
    local_branches=$(git branch | sed 's/\* //' | sed 's/ //g')

    echo "🔄 Starting remote branch synchronization..."

    # 6. Create local branches for ones that only exist on remote
    # [Fix] Use Zsh's ${(f)} flag due to differences in variable handling vs. Bash.
    # This splits the $remote_branches variable by newline for iteration.
    for branch in ${(f)remote_branches}; do
        if echo "$local_branches" | grep -q "^$branch$"; then
            echo "✅ Branch already exists locally: $branch"
        else
            echo "➕ Creating local branch: $branch"
            git branch --track "$branch" "origin/$branch"
        fi
    done

    # 7. Clean up local branches that were deleted from remote.
    #    Only branches whose upstream is gone are deleted. Branches that were
    #    never pushed (no upstream) are kept so unpushed work is not lost.
    echo "🧹 Checking for local-only branches..."

    RED='\033[0;31m'
    YELLOW='\033[0;33m'
    NC='\033[0m'

    for branch in $(git for-each-ref --format='%(refname:short)' refs/heads); do
        [ "$branch" = "$current_branch" ] && continue
        git show-ref --quiet "refs/remotes/origin/$branch" && continue
        if [ "$(git for-each-ref --format='%(upstream:track)' "refs/heads/$branch")" = "[gone]" ]; then
            echo -e "${RED}🔥 Deleting local branch (no longer on remote): $branch${NC}"
            git branch -D "$branch"
        else
            echo -e "${YELLOW}⚠️  Keeping local branch that was never pushed: $branch${NC}"
        fi
    done

    # 8. Switch back to the current branch and pull
    echo "⤵️  Switching to $current_branch and pulling latest changes..."
    git switch "$current_branch"
    git pull

    echo "✅ Done!"
}
