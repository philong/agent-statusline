# agent-statusline

Status line scripts for [Claude Code](https://code.claude.com/docs/en/statusline) and [Antigravity CLI](https://antigravity.google/docs/cli/statusline/) (`agy`).

| Script | Shows |
| --- | --- |
| `claude/statusline.sh` | Folder and git branch, model and effort, context usage, prompt cache, lines changed, 5-hour and 7-day usage |
| `antigravity-cli/statusline.sh` | Git branch, mode and model, context usage, cache hit ratio, cost, open PR/MR, running work, agent state, quotas |
| `antigravity-cli/title.sh` | Terminal title: state icon, folder, conversation title |

Segments with no data are hidden.

## Requirements

- Bash 4 or later, `jq`, and `git`
- A terminal using a [Nerd Font](https://www.nerdfonts.com/), for the icons
- Optional, for the PR/MR link in `agy`: `gh` (GitHub) or `glab` (GitLab), logged in

Written for Linux with GNU coreutils.

## Claude Code

1. From this repository, copy the script and make it executable:

   ```sh
   cp claude/statusline.sh ~/.claude/statusline.sh
   chmod +x ~/.claude/statusline.sh
   ```

   To get updates with `git pull`, symlink instead. Keep the clone where it is, or the link breaks:

   ```sh
   ln -sf "$PWD/claude/statusline.sh" ~/.claude/statusline.sh
   ```

2. Add this to `~/.claude/settings.json`:

   ```json
   {
     "statusLine": {
       "type": "command",
       "command": "exec ~/.claude/statusline.sh"
     }
   }
   ```

   `exec` replaces the wrapper `sh` process with the script so a cancellation or timeout kill terminates the script directly instead of leaving it orphaned.

## Antigravity CLI

1. From this repository, copy the scripts and make them executable:

   ```sh
   cp antigravity-cli/*.sh ~/.gemini/antigravity-cli/
   chmod +x ~/.gemini/antigravity-cli/{statusline,title}.sh
   ```

   To get updates with `git pull`, symlink instead. Keep the clone where it is, or the link breaks:

   ```sh
   ln -sf "$PWD"/antigravity-cli/*.sh ~/.gemini/antigravity-cli/
   ```

2. Add this to `~/.gemini/antigravity-cli/settings.json`:

   ```json
   {
     "statusLine": {
       "type": "command",
       "command": "exec ~/.gemini/antigravity-cli/statusline.sh"
     },
     "title": {
       "type": "command",
       "command": "exec ~/.gemini/antigravity-cli/title.sh"
     }
   }
   ```

   `exec` replaces the wrapper `sh` process with the script so a timeout kill terminates the script directly instead of leaving it orphaned.

To keep the built-in status line as well, set `"stack_with_default": true` inside `statusLine`. The script then leaves out the fields the built-in line already shows.

If your settings file already has content, merge these keys into it instead of replacing the file.

## Check that it works

Pipe a sample payload into a script:

```sh
echo '{"workspace":{"current_dir":"'"$PWD"'"},"model":{"display_name":"Test model"},"context_window":{"used_percentage":42}}' \
  | ./claude/statusline.sh
```

You should see the folder, the model, and a context bar at 42%. If icons appear as boxes, your terminal is not using a Nerd Font.

## License

[MIT](LICENSE)
