# fish completion for egomat
#
# install.sh installs this into fish's vendor_completions.d directory
# (${XDG_DATA_HOME:-~/.local/share}/fish/vendor_completions.d or
# /usr/share/fish/vendor_completions.d). For a manual install, copy it to
# ~/.config/fish/completions/egomat.fish

# Positional words typed after the subcommand, one per line. Options and
# their values do not count; "--" ends option parsing.
function __egomat_positionals
    set -l tokens (commandline -opc)
    set -l seen 0
    set -l skip 0
    for t in $tokens
        if test $skip -eq 1
            set skip 0
            continue
        end
        if test $seen -eq 0
            switch $t
                case convert optimize resize info formats doctor assistant gui menu install uninstall version help completion
                    set seen 1
            end
            continue
        end
        switch $t
            case '--'
                break
            case '--*'
                continue
            case '-f' '--format' '-q' '--quality' '-r' '--resize' '--size' '-o' '--outdir' '--output-dir' '-s' '--suffix' '-l' '--level' '--on-conflict' '--prefix' '--preset' '--files-from' '--files-from0' '--from' '--to'
                set skip 1
            case '-*'
                continue
            case '*'
                echo $t
        end
    end
end

# Preset names for --preset: the file names in the presets directory
# (~/.config/egomat/presets, or under XDG_CONFIG_HOME), one file per preset.
function __fish_egomat_presets
    set -l dir "$HOME/.config/egomat/presets"
    if set -q XDG_CONFIG_HOME
        set dir "$XDG_CONFIG_HOME/egomat/presets"
    end
    for p in $dir/*
        if test -f "$p"
            basename -- "$p"
        end
    end
end

# No file completion by default; it is re-enabled per command below.
complete -c egomat -f

# Global options. --quiet/--verbose also work after convert, optimize,
# resize, and info; --no-ui/--ui belong before the command only.
complete -c egomat -n '__fish_use_subcommand; or __fish_seen_subcommand_from convert optimize resize info' -l quiet -d 'print only errors'
complete -c egomat -n '__fish_use_subcommand; or __fish_seen_subcommand_from convert optimize resize info' -l verbose -d 'print backend decisions and errors'
complete -c egomat -n __fish_use_subcommand -l no-ui -d 'never open dialogs'
complete -c egomat -n __fish_use_subcommand -l config -r -F -d 'read defaults from FILE instead of ~/.config/egomat/config'
complete -c egomat -n __fish_use_subcommand -l ui -d 'open dialogs when available'
complete -c egomat -s h -l help -d 'show help and exit'

# Commands.
complete -c egomat -n __fish_use_subcommand -a convert -d 'convert images to a different format'
complete -c egomat -n __fish_use_subcommand -a optimize -d 'shrink images in place or into new files'
complete -c egomat -n __fish_use_subcommand -a resize -d 'resize images into new files'
complete -c egomat -n __fish_use_subcommand -a info -d 'show image properties'
complete -c egomat -n __fish_use_subcommand -a formats -d 'list installed image tools and target formats'
complete -c egomat -n __fish_use_subcommand -a doctor -d 'check this machine and suggest fixes'
complete -c egomat -n __fish_use_subcommand -a assistant -d 'interactive wizard for file-manager use'
complete -c egomat -n __fish_use_subcommand -a menu -d 'entry point used by the desktop actions'
complete -c egomat -n __fish_use_subcommand -a install -d 'install the command and desktop actions'
complete -c egomat -n __fish_use_subcommand -a uninstall -d 'remove an install recorded by install.sh'
complete -c egomat -n __fish_use_subcommand -a completion -d 'print shell completion for Bash, Zsh, or Fish'
complete -c egomat -n __fish_use_subcommand -a version -d 'print the Egomat version'
complete -c egomat -n __fish_use_subcommand -a help -d 'show help for Egomat or for one command'

# Option values.
complete -c egomat -n '__fish_seen_subcommand_from convert' -s f -l format -x -a 'png jpg jpeg webp avif gif bmp tiff tif ico pdf' -d 'target format'
complete -c egomat -n '__fish_seen_subcommand_from optimize' -s l -l level -x -a 'light lossless fast balanced normal default mid aggressive max maximum strong heavy' -d 'optimization level'
complete -c egomat -n '__fish_seen_subcommand_from convert optimize resize' -s o -l outdir -l output-dir -r -f -a '(__fish_complete_directories)' -d 'output directory'
complete -c egomat -n '__fish_seen_subcommand_from convert optimize resize' -l on-conflict -x -a 'rename skip overwrite ask' -d 'what to do when the output exists'
complete -c egomat -n '__fish_seen_subcommand_from convert optimize resize' -l preset -x -a '(__fish_egomat_presets)' -d 'apply the named preset defaults'
complete -c egomat -n '__fish_seen_subcommand_from install uninstall' -l prefix -r -f -a '(__fish_complete_directories)' -d 'install under DIR'

# Per-command options.
complete -c egomat -n '__fish_seen_subcommand_from formats' -l from -x -a 'png jpg jpeg webp avif gif bmp tiff tif ico pdf svg svgz' -d 'source format of the conversion to check'
complete -c egomat -n '__fish_seen_subcommand_from formats' -l to -x -a 'png jpg jpeg webp avif gif bmp tiff tif ico pdf' -d 'target format of the conversion to check'
complete -c egomat -n '__fish_seen_subcommand_from convert resize' -s q -l quality -x -d 'quality 1-100 for lossy formats'
complete -c egomat -n '__fish_seen_subcommand_from convert' -s r -l resize -l size -x -d 'resize geometry, e.g. 1920x1080'
complete -c egomat -n '__fish_seen_subcommand_from convert' -s s -l suffix -x -d 'add SUFFIX to the new file name'
complete -c egomat -n '__fish_seen_subcommand_from convert resize' -l overwrite -d 'shorthand for --on-conflict overwrite'
complete -c egomat -n '__fish_seen_subcommand_from convert' -l keep-metadata -d 'do not strip EXIF/ICC data'
complete -c egomat -n '__fish_seen_subcommand_from convert' -l delete-source -d 'remove the source after conversion'
complete -c egomat -n '__fish_seen_subcommand_from convert optimize resize info' -l recursive -d 'accept directories and process image files inside'
complete -c egomat -n '__fish_seen_subcommand_from convert optimize resize info' -l files-from -r -d 'read input paths from FILE, one per line (- for stdin)'
complete -c egomat -n '__fish_seen_subcommand_from convert optimize resize info' -l files-from0 -r -d 'read NUL-delimited input paths from FILE'
complete -c egomat -n '__fish_seen_subcommand_from info' -l json -d 'print one JSON document for scripts'
complete -c egomat -n '__fish_seen_subcommand_from convert optimize resize' -l dry-run -d 'show the plan and write nothing'
complete -c egomat -n '__fish_seen_subcommand_from convert optimize resize' -l fail-fast -d 'stop processing after the first failure'
complete -c egomat -n '__fish_seen_subcommand_from convert optimize resize' -l no-progress -d 'do not draw the one-line progress display'
complete -c egomat -n '__fish_seen_subcommand_from optimize' -s s -l suffix -x -d 'write to a new name instead of in place'
complete -c egomat -n '__fish_seen_subcommand_from optimize' -l backup -d 'keep a copy of the original before writing'
complete -c egomat -n '__fish_seen_subcommand_from optimize' -l force -d 'replace even when the candidate is not smaller'
complete -c egomat -n '__fish_seen_subcommand_from resize' -s s -l suffix -x -d 'file-name suffix (default: -resized)'
complete -c egomat -n '__fish_seen_subcommand_from install uninstall' -l user -d 'install for the current user (default)'
complete -c egomat -n '__fish_seen_subcommand_from install uninstall' -l system -d 'install into /usr/local'
complete -c egomat -n '__fish_seen_subcommand_from install' -l no-kde -d 'skip the KDE/Dolphin service menu'
complete -c egomat -n '__fish_seen_subcommand_from install' -l no-freedesktop -d 'skip the file-manager actions'
complete -c egomat -n '__fish_seen_subcommand_from install' -l no-app -d 'skip the application-menu entry'
complete -c egomat -n '__fish_seen_subcommand_from install' -l no-completions -d 'skip the Bash, Zsh, and Fish completions'
complete -c egomat -n '__fish_seen_subcommand_from install' -l gui -d 'also build egomat-gui from a sibling checkout (needs Go)'
complete -c egomat -n '__fish_seen_subcommand_from install' -l no-gui -d 'do not build egomat-gui (default)'
complete -c egomat -n '__fish_seen_subcommand_from install uninstall' -s n -l dry-run -d 'print what would be done, change nothing'

# Positional words.
complete -c egomat -n '__fish_seen_subcommand_from help; and test (__egomat_positionals | count) -eq 0' -a 'convert optimize resize info formats doctor assistant menu install uninstall version help completion' -d 'command'
complete -c egomat -n '__fish_seen_subcommand_from completion; and test (__egomat_positionals | count) -eq 0' -a 'bash zsh fish' -d 'shell'
complete -c egomat -n '__fish_seen_subcommand_from menu; and test (__egomat_positionals | count) -eq 0' -a 'convert optimize resize info' -d 'action'
complete -c egomat -n '__fish_seen_subcommand_from menu; and test (__egomat_positionals | count) -eq 1; and __egomat_positionals | string match -q convert' -a 'png jpg jpeg webp avif gif bmp tiff tif ico pdf custom'
complete -c egomat -n '__fish_seen_subcommand_from menu; and test (__egomat_positionals | count) -eq 1; and __egomat_positionals | string match -q optimize' -a 'light lossless fast balanced normal default mid aggressive max maximum strong heavy ask'

# File arguments. resize takes a geometry first; menu takes ACTION [PARAM].
complete -c egomat -n '__fish_seen_subcommand_from convert optimize info assistant' -F
complete -c egomat -n '__fish_seen_subcommand_from resize; and test (__egomat_positionals | count) -ge 1' -F
complete -c egomat -n '__fish_seen_subcommand_from menu; and test (__egomat_positionals | count) -ge 2' -F
