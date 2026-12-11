# ZSH config



## wt / tmux-wt

- `wt add|rm|list|sw` — git worktree wrapper (worktrees live in `~/worktree/<repo>/<branch>`).
- `tmux-wt add <wt add args>` — create a worktree (like `wt add`) plus its tmux session, then switch to it.
- `tmux-wt sw [name]` — switch to an *existing* worktree tmux session (never creates one).
- `tmux-wt clean` — kill tmux sessions whose worktree under `~/worktree` is gone.

tmux integration (`prefix W` popup + auto-clean hooks) is in `tmux/wt.tmux`. On each new machine, after
pulling this repo, add one line to `~/.tmux.conf.local`:

    if-shell '[ -f ~/.zsh/tmux/wt.tmux ]' 'source-file ~/.zsh/tmux/wt.tmux'
