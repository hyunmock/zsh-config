# tmux integration for tmux-wt (~/.zsh/functions/tmux-wt.zsh)
# Load from ~/.tmux.conf.local with:
#   if-shell '[ -f ~/.zsh/tmux/wt.tmux ]' 'source-file ~/.zsh/tmux/wt.tmux'

# prefix W : pick a worktree of the current pane's repo -> its tmux session (created on demand)
bind W display-popup -E -w 80% -h 60% -d "#{pane_current_path}" "zsh -c 'source ~/.zsh/functions/tmux-wt.zsh; tmux-wt sw'"

# kill sessions whose worktree directory is gone (set-hook -g overwrites, so reloading is safe)
set-hook -g client-session-changed "run-shell -b \"zsh -c 'source ~/.zsh/functions/tmux-wt.zsh; tmux-wt clean'\""
set-hook -g client-attached        "run-shell -b \"zsh -c 'source ~/.zsh/functions/tmux-wt.zsh; tmux-wt clean'\""
