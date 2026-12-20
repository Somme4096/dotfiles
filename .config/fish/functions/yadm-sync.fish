function yadm-sync --wraps='fx ask --yolo --no-save' --description 'Sync yadm dotfiles with fx'
    fx ask --yolo --no-save $argv "Sync yadm to/from remote under 30 seconds. Use the yadm command. Resolve conflicts only by newest. Commit semantically, push."
end
