# ZSH config



## wt / tmux-wt

- `wt add|rm|list|sw` — git worktree wrapper (worktrees live in `~/worktree/<repo>/<branch>`).
- `tmux-wt sw [name]` — open/switch to a worktree's tmux session (created on demand).
- `tmux-wt clean` — kill tmux sessions whose worktree under `~/worktree` is gone.

tmux integration (`prefix W` popup + auto-clean hooks) is in `tmux/wt.tmux`. On each new machine, after
pulling this repo, add one line to `~/.tmux.conf.local`:

    if-shell '[ -f ~/.zsh/tmux/wt.tmux ]' 'source-file ~/.zsh/tmux/wt.tmux'
