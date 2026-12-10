# tmux-wt - tmux sessions for git worktrees (builds on wt.zsh, which stays tmux-agnostic)
# tmux-wt sw [worktree-name] : fzf-pick (or name) a worktree of this repo, create its tmux session if
#                              missing, then switch-client (inside tmux) or attach (outside)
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

# create the session for a worktree path if needed, then go there
_tmux_wt_open() {
    local p="$1" name
    name=$(_tmux_wt_session_name "$p")
    # same short name already used by a different worktree -> fall back to the full dir name
    if tmux has-session -t "=$name" 2>/dev/null &&
       [[ "$(tmux display-message -p -t "=$name:" '#{session_path}' 2>/dev/null)" != "$p" ]]; then
        name=$(_tmux_wt_session_name "$p" full)
    fi
    if ! tmux has-session -t "=$name" 2>/dev/null; then
        tmux new-session -d -s "$name" -c "$p" || return 1
    fi
    if [[ -n "$TMUX" ]]; then
        tmux switch-client -t "=$name"
    else
        tmux attach-session -t "=$name"
    fi
}

_tmux_wt_switch() {
    local target="$1"

    if ! git rev-parse --show-toplevel >/dev/null 2>&1; then
        echo "Error: Not a git repository."
        return 1
    fi

    local raw_entries
    raw_entries=$(_wt_entries)
    [[ -z "$raw_entries" ]] && { echo "Error: No worktrees found."; return 1; }

    if [[ -n "$target" ]]; then
        local matches
        matches=$(echo "$raw_entries" | awk -F'\t' -v p="$target" -v n="${target:t}" '$1 == p || $2 == n')
        if [[ -z "$matches" ]]; then
            echo "Error: No worktree matching '$target'"
            return 1
        elif [[ $(echo "$matches" | wc -l) -gt 1 ]]; then
            echo "Error: Multiple worktrees matching '$target':"
            echo "$matches" | cut -f2
            return 1
        fi
        _tmux_wt_open "${matches%%$'\t'*}"
        return
    fi

    if ! command -v fzf >/dev/null 2>&1; then
        echo "Error: fzf is not installed. Please install fzf to use tmux-wt sw."
        return 1
    fi

    local selected
    selected=$(echo "$raw_entries" | _wt_format_entries |
        fzf --height=40% --reverse --prompt="Select worktree: " --with-nth=2 --delimiter='\t') || return 1
    [[ -n "$selected" ]] && _tmux_wt_open "${selected%%$'\t'*}"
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
        sw|switch) shift; _tmux_wt_switch "$@" ;;
        clean)     _tmux_wt_clean ;;
        *)
            echo "Usage: tmux-wt sw [worktree-name]   open/switch to a worktree's tmux session"
            echo "       tmux-wt clean                kill sessions whose worktree is gone"
            return 1
            ;;
    esac
}

_tmux-wt() {
    local -a subcmds names
    if (( CURRENT == 2 )); then
        subcmds=(
            'sw:open or switch to a worktree tmux session'
            'clean:kill tmux sessions whose worktree is gone'
        )
        _describe -t commands 'tmux-wt command' subcmds
    elif (( CURRENT == 3 )) && [[ "${words[2]}" == (sw|switch) ]]; then
        names=(${(f)"$(_wt_entries 2>/dev/null | awk -F'\t' '{ print $2 ":" $1 }')"})
        (( ${#names} )) && _describe -t worktrees 'worktree' names -S ''
    fi
}
(( $+functions[compdef] )) && compdef _tmux-wt tmux-wt
