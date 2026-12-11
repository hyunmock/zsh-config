# tmux-wt - tmux sessions for git worktrees (builds on wt.zsh, which stays tmux-agnostic)
# tmux-wt add <wt add args> : create a worktree (like `wt add`) plus its tmux session, then switch/attach to it
# tmux-wt sw [worktree-name] : fzf-pick (or name) an EXISTING tmux session of this repo's worktrees and
#                              switch-client (inside tmux) or attach (outside); never creates anything
# tmux-wt clean              : kill tmux sessions whose worktree directory under $WT_ROOT is gone

source "${${(%):-%x}:A:h}/wt.zsh"

# <repo>_<last segment of branch> for linked worktrees ('feature/x' -> 'x'), <repo> for the main worktree.
# '.', ':' and '-' -> '_' (one separator style). With "full" as 2nd arg, use the whole worktree dir name instead of the branch tail
# (disambiguates e.g. feature/x vs fix/x).
_tmux_wt_session_name() {
    local p="$1" mode="$2" main name br
    main=$(git -C "$p" worktree list --porcelain 2>/dev/null | awk '/^worktree /{print substr($0,10); exit}')
    if [[ -z "$main" || "$p" == "$main" ]]; then
        name="${${main:-$p}:t}"
    else
        br=$(git -C "$p" symbolic-ref --short -q HEAD 2>/dev/null)
        if [[ "$mode" == full || -z "$br" ]]; then br="${p:t}"; else br="${br##*/}"; fi
        name="${main:t}_${br}"
    fi
    echo "${name//[.:-]/_}"
}

# existing session whose directory is worktree path $1 (prints its name; fails if none)
_tmux_wt_find_session() {
    local p="$1" n sp
    while IFS=$'\t' read -r n sp; do
        [[ "$sp" == "$p" ]] && { echo "$n"; return 0; }
    done < <(tmux list-sessions -F "#{session_name}"$'\t'"#{session_path}" 2>/dev/null)
    return 1
}

# switch-client (inside tmux) or attach (outside) to an existing session
_tmux_wt_go() {
    if [[ -n "$TMUX" ]]; then
        tmux switch-client -t "=$1"
    else
        tmux attach-session -t "=$1"
    fi
}

# create the session for a worktree path (reuse if one already exists), then go there
_tmux_wt_open() {
    local p="$1" name
    name=$(_tmux_wt_find_session "$p")
    if [[ -z "$name" ]]; then
        name=$(_tmux_wt_session_name "$p")
        # same short name already used by a different worktree -> fall back to the full dir name
        tmux has-session -t "=$name" 2>/dev/null && name=$(_tmux_wt_session_name "$p" full)
        tmux has-session -t "=$name" 2>/dev/null ||
            tmux new-session -d -s "$name" -c "$p" || return 1
    fi
    _tmux_wt_go "$name"
}

# tmux-wt add: create worktree via `wt add` (same args), then its tmux session, then go there
_tmux_wt_add() {
    local out p
    out=$(_wt_add "$@") || { [[ -n "$out" ]] && echo "$out"; return 1; }
    p="${out##*$'\n'}"
    [[ -d "$p" ]] || { [[ -n "$out" ]] && echo "$out"; return 1; }
    _tmux_wt_open "$p"
}

# tmux-wt sw: switch to an EXISTING session of one of this repo's worktrees (never creates anything)
_tmux_wt_switch() {
    local target="$1"

    if ! git rev-parse --show-toplevel >/dev/null 2>&1; then
        echo "Error: Not a git repository."
        return 1
    fi

    local raw_entries
    raw_entries=$(_wt_entries)
    [[ -z "$raw_entries" ]] && { echo "Error: No worktrees found."; return 1; }

    local p wname _br sess
    local -a lines   # "session<TAB>worktree-name<TAB>path"
    while IFS=$'\t' read -r p wname _br; do
        sess=$(_tmux_wt_find_session "$p") && lines+=("$sess"$'\t'"$wname"$'\t'"$p")
    done <<< "$raw_entries"

    if [[ -n "$target" ]]; then
        local -a m
        m=(${(M)lines:#*$'\t'${target:t}$'\t'*} ${(M)lines:#*$'\t'$target})
        m=(${(u)m})
        if (( ${#m} == 0 )); then
            echo "Error: No existing tmux session for worktree '$target' (create it with: tmux-wt add)"
            return 1
        elif (( ${#m} > 1 )); then
            echo "Error: Multiple sessions matching '$target':"
            printf '%s\n' "${(@)m%%$'\t'*}"
            return 1
        fi
        _tmux_wt_go "${m[1]%%$'\t'*}"
        return
    fi

    (( ${#lines} )) || { echo "Error: No existing tmux sessions for this repo's worktrees (create one with: tmux-wt add)"; return 1; }

    if ! command -v fzf >/dev/null 2>&1; then
        echo "Error: fzf is not installed. Please install fzf to use tmux-wt sw."
        return 1
    fi

    local selected
    selected=$(printf '%s\n' "${lines[@]}" |
        fzf --height=40% --reverse --prompt="Select session: " --with-nth=1,2 --delimiter=$'\t') || return 1
    [[ -n "$selected" ]] && _tmux_wt_go "${selected%%$'\t'*}"
}

_tmux_wt_clean() {
    tmux has-session 2>/dev/null || return 0

    local root name p s o c fb
    local -a orphans clients
    root="$(_wt_root)"
    while IFS=$'\t' read -r name p; do
        [[ "$p" == "$root"/* && ! -d "$p" ]] && orphans+=("$name")
    done < <(tmux list-sessions -F "#{session_name}"$'\t'"#{session_path}" 2>/dev/null)
    (( ${#orphans} )) || return 0

    # a surviving session to move clients to
    for s in ${(f)"$(tmux list-sessions -F '#{session_name}')"}; do
        (( ${orphans[(Ie)$s]} )) || { fb="$s"; break; }
    done

    for o in $orphans; do
        clients=(${(f)"$(tmux list-clients -t "=$o" -F '#{client_name}' 2>/dev/null)"})
        if (( ${#clients} )); then
            if [[ -z "$fb" ]]; then
                fb="home"
                tmux new-session -d -s "$fb" -c "$HOME" || continue
            fi
            for c in $clients; do tmux switch-client -c "$c" -t "=$fb"; done
        fi
        tmux kill-session -t "=$o"
    done
}

tmux-wt() {
    if ! command -v tmux >/dev/null 2>&1; then
        echo "Error: tmux is not installed."
        return 1
    fi
    case "$1" in
        add)       shift; _tmux_wt_add "$@" ;;
        sw|switch) shift; _tmux_wt_switch "$@" ;;
        clean)     _tmux_wt_clean ;;
        *)
            echo "Usage: tmux-wt add <wt add args>    create worktree + its tmux session and go there"
            echo "       tmux-wt sw [worktree-name]   switch to an existing worktree tmux session"
            echo "       tmux-wt clean                kill sessions whose worktree is gone"
            return 1
            ;;
    esac
}

_tmux-wt() {
    local -a subcmds names
    if (( CURRENT == 2 )); then
        subcmds=(
            'add:create worktree + tmux session'
            'sw:switch to an existing worktree tmux session'
            'clean:kill tmux sessions whose worktree is gone'
        )
        _describe -t commands 'tmux-wt command' subcmds
    elif (( CURRENT == 3 )) && [[ "${words[2]}" == add ]]; then
        names=(${(f)"$(git for-each-ref --format='%(refname:short)' refs/heads/ 2>/dev/null)"})
        (( ${#names} )) && _describe -t branches 'branch name' names
    elif (( CURRENT == 3 )) && [[ "${words[2]}" == (sw|switch) ]]; then
        local p wname _br
        while IFS=$'\t' read -r p wname _br; do
            _tmux_wt_find_session "$p" >/dev/null && names+=("$wname:$p")
        done < <(_wt_entries 2>/dev/null)
        (( ${#names} )) && _describe -t worktrees 'worktree' names -S ''
    fi
}
(( $+functions[compdef] )) && compdef _tmux-wt tmux-wt
