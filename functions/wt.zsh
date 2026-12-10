# wt - git worktree wrapper
# Worktrees live in $WT_ROOT/<repo>/<branch> ($WT_ROOT defaults to ~/worktree; '/' in branch -> '-')
# wt add [opts] <branch-name> [start-point] : create worktree + copy .env/CLAUDE.md/AGENTS.md + cd
# wt add -b <new-branch> [start-point]      : same, always creating a new branch
# wt remove|rm [opts] <name|path>      : git worktree remove (names resolved within this repo's worktrees; all git options passed through)
# wt list                               : list this repo's worktrees as "name  [branch]  path"
# wt switch | wt sw [worktree-name]     : fzf-pick (or jump directly by name) an existing worktree and cd into it
# wt <anything-else>                    : passthrough to `git worktree`

# worktree root; override with WT_ROOT
_wt_root() { echo "${WT_ROOT:-$HOME/worktree}"; }

# $WT_ROOT/<repo> for the current repo (<repo> = basename of the main worktree)
_wt_base() {
    local main
    main=$(git worktree list --porcelain 2>/dev/null | awk '/^worktree /{print substr($0,10); exit}')
    [[ -z "$main" ]] && return 1
    echo "$(_wt_root)/${main:t}"
}

# path\tname\tbranch for the main worktree and every worktree under $WT_ROOT/<repo>
_wt_entries() {
    local base main
    base=$(_wt_base)
    if [[ -z "$base" ]]; then
        echo "Error: Not a git repository." >&2
        return 1
    fi
    main=$(git worktree list --porcelain | awk '/^worktree /{print substr($0,10); exit}')

    git worktree list --porcelain | awk -v base="$base" -v main="$main" '
        function ok(p) { return p == main || (index(p, base "/") == 1 && index(substr(p, length(base) + 2), "/") == 0) }
        /^worktree /  { path = substr($0, 10); n = split(path, a, "/"); name = a[n] }
        /^branch /    { b = $0; sub(/^branch refs\/heads\//, "", b); if (ok(path)) print path "\t" name "\t" b }
        /^detached$/  { if (ok(path)) print path "\t" name "\t(detached)" }
    '
}

# reads path\tname\tbranch lines from stdin, emits path\t"name  [branch]  path" aligned
_wt_format_entries() {
    awk -F'\t' '
    {
        path[NR] = $1; name[NR] = $2
        b = "[" $3 "]"
        if (length($2) > namew) namew = length($2)
        if (length(b) > branchw) branchw = length(b)
        brack[NR] = b
    }
    END {
        for (i = 1; i <= NR; i++) {
            printf "%s\t%-" namew "s  %-" branchw "s  %s\n", path[i], name[i], brack[i], path[i]
        }
    }'
}

_wt_add() {
    local -a git_opts pos
    local branch_opt="" branch_val=""
    while (( $# )); do
        case "$1" in
            -b|-B)
                branch_opt="$1"; branch_val="$2"; git_opts+=("$1" "$2"); shift 2 || { echo "Error: $branch_opt requires a value"; return 1; } ;;
            --reason|--orphan)
                if [[ "$1" == --reason ]]; then git_opts+=("$1" "$2"); shift 2 || return 1; else git_opts+=("$1"); shift; fi ;;
            --reason=*|-*) git_opts+=("$1"); shift ;;
            --) shift; pos+=("$@"); break ;;
            *) pos+=("$1"); shift ;;
        esac
    done

    local branch_name start_point
    if [[ -n "$branch_opt" ]]; then
        branch_name="$branch_val"; start_point="${pos[1]}"
    else
        branch_name="${pos[1]}"; start_point="${pos[2]}"
    fi

    if [[ -z "$branch_name" ]]; then
        echo "Usage: wt add [git-worktree-add options] <branch-name> [start-point]"
        echo "       wt add -b <new-branch> [start-point]"
        return 1
    fi

    local repo_root base
    repo_root=$(git rev-parse --show-toplevel 2>/dev/null)
    base=$(_wt_base)
    if [[ -z "$repo_root" || -z "$base" ]]; then
        echo "Error: Not a git repository."
        return 1
    fi

    # $WT_ROOT/<repo>/<branch>  ('/' in branch names becomes '-')
    local wt_path="$base/${branch_name//\//-}"
    if [[ -e "$wt_path" ]]; then
        echo "Error: Path already exists: $wt_path"
        return 1
    fi
    mkdir -p "$base" || return 1

    if [[ -n "$branch_opt" ]]; then
        git worktree add "${git_opts[@]}" "$wt_path" ${start_point:+"$start_point"} || return 1
    elif git show-ref --verify --quiet "refs/heads/$branch_name"; then
        git worktree add "${git_opts[@]}" "$wt_path" "$branch_name" || return 1
    else
        git worktree add "${git_opts[@]}" -b "$branch_name" "$wt_path" ${start_point:+"$start_point"} || return 1
    fi

    local f
    for f in .env CLAUDE.md AGENTS.md; do
        [[ -f "$repo_root/$f" ]] && cp "$repo_root/$f" "$wt_path/$f"
    done

    cd "$wt_path" && pwd
}

# wt remove [git-worktree-remove options] <worktree-name|path>...
# sibling worktree names are resolved to paths; all options are passed to git.
_wt_remove() {
    local -a args targets
    local arg match
    local -a entries
    entries=(${(f)"$(_wt_entries 2>/dev/null)"})
    for arg in "$@"; do
        if [[ "$arg" == -* ]]; then
            args+=("$arg")
            continue
        fi
        if [[ "$arg" != */* ]]; then
            match=""
            local e
            for e in $entries; do
                [[ "${${(ps:\t:)e}[2]}" == "$arg" ]] && { match="${e%%$'\t'*}"; break; }
            done
            arg="${match:-$arg}"
        fi
        [[ "$arg" == */* ]] && arg="${arg:A}"
        args+=("$arg")
        targets+=("$arg")
    done

    # If the shell is inside a worktree being removed, step out to the main worktree first
    # (restored if the removal fails).
    local main saved="$PWD" t inside=0
    main=$(git worktree list --porcelain 2>/dev/null | awk '/^worktree /{print substr($0,10); exit}')
    for t in $targets; do
        [[ "$PWD" == "$t" || "$PWD" == "$t"/* ]] && inside=1
    done
    if (( inside )) && [[ -n "$main" ]]; then
        cd "$main" || return 1
        git worktree remove "${args[@]}" || { cd "$saved"; return 1; }
        pwd
    else
        git worktree remove "${args[@]}"
    fi
}

_wt_list() {
    local current_path
    current_path=$(git rev-parse --show-toplevel 2>/dev/null)
    if [[ -z "$current_path" ]]; then
        echo "Error: Not a git repository."
        return 1
    fi

    _wt_entries | _wt_format_entries | while IFS=$'\t' read -r wt_path display; do
        echo "$display"
    done
}

_wt_switch() {
    local target="$1"

    local current_path
    current_path=$(git rev-parse --show-toplevel 2>/dev/null)
    if [[ -z "$current_path" ]]; then
        echo "Error: Not a git repository."
        return 1
    fi

    local raw_entries formatted_entries
    raw_entries=$(_wt_entries | awk -F'\t' -v cur="$current_path" '$1 != cur')
    formatted_entries=$(echo "$raw_entries" | _wt_format_entries)

    if [[ -n "$target" ]]; then
        local target_name="${target:t}"
        local matches
        matches=$(echo "$raw_entries" | awk -F'\t' -v p="$target" -v n="$target_name" '$1 == p || $2 == n')

        if [[ -z "$matches" ]]; then
            echo "Error: No worktree matching '$target'"
            return 1
        elif [[ $(echo "$matches" | wc -l) -gt 1 ]]; then
            echo "Error: Multiple worktrees matching '$target':"
            echo "$matches" | cut -f2
            return 1
        fi

        local target_path="${matches%%$'\t'*}"
        cd "$target_path" && pwd || echo "Failed to change directory"
        return
    fi

    if ! command -v fzf >/dev/null 2>&1; then
        echo "Error: fzf is not installed. Please install fzf to use wt switch."
        return 1
    fi

    local selected
    selected=$(echo "$formatted_entries" | fzf --height=40% --reverse --prompt="Select worktree: " --with-nth=2 --delimiter='\t')

    if [[ -n "$selected" ]]; then
        local target_path="${selected%%$'\t'*}"
        cd "$target_path" && pwd || echo "Failed to change directory"
    else
        echo "No worktree selected"
        return 1
    fi
}

wt() {
    case "$1" in
        add)
            shift
            _wt_add "$@"
            ;;
        remove|rm)
            shift
            _wt_remove "$@"
            ;;
        list)
            if [[ -n "$2" ]]; then
                git worktree "$@"
            else
                _wt_list
            fi
            ;;
        switch|sw)
            shift
            _wt_switch "$@"
            ;;
        *)
            git worktree "$@"
            ;;
    esac
}

_wt() {
    local -a subcmds branches

    case $CURRENT in
        2)
            subcmds=(
                'add:create worktree + branch'
                'remove:remove a worktree'
                'rm:remove a worktree'
                'list:list worktrees of this repo'
                'switch:fzf-pick an existing worktree'
                'sw:fzf-pick an existing worktree'
            )
            _describe -t commands 'wt command' subcmds
            return
            ;;
    esac

    case ${words[2]} in
        add)
            case $CURRENT in
                3)
                    branches=(${(f)"$(git for-each-ref --format='%(refname:short)' refs/heads/ 2>/dev/null)"})
                    _describe -t branches 'branch name' branches
                    ;;
            esac
            ;;
        remove|rm)
            compadd -- ${(f)"$(_wt_entries 2>/dev/null | cut -f2)"}
            ;;
        switch|sw)
            local -a wt_entries
            local cur
            cur=$(git rev-parse --show-toplevel 2>/dev/null)
            wt_entries=(${(f)"$(_wt_entries 2>/dev/null | awk -F'\t' -v cur="$cur" '$1 != cur { print $2 ":" $1 }')"})
            (( ${#wt_entries} )) && _describe -t worktrees 'worktree' wt_entries -S ''
            ;;
        *)
            _git
            ;;
    esac
}
(( $+functions[compdef] )) && compdef _wt wt
