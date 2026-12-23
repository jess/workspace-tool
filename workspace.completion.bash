_workspace_completions() {
    local cur prev words cword
    _init_completion || return

    local commands="new pull resume stop snapshot procs delete info list ports caddy-sync install-hooks"
    local config_file="$HOME/.workspaces.yml"

    # Complete subcommand
    if [[ $cword -eq 1 ]]; then
        COMPREPLY=($(compgen -W "$commands" -- "$cur"))
        return
    fi

    local command="${words[1]}"

    # Complete project name (or flags for resume/list)
    if [[ $cword -eq 2 ]]; then
        local projects
        projects=$(awk '/^  [a-zA-Z_-]+:$/ { proj = $1; gsub(/:$/, "", proj); print proj }' "$config_file" 2>/dev/null)
        if [[ "$command" == "resume" ]]; then
            COMPREPLY=($(compgen -W "--all --snapshot --no-procs $projects" -- "$cur"))
        elif [[ "$command" == "list" ]]; then
            COMPREPLY=($(compgen -W "--pr --running --recent $projects" -- "$cur"))
        elif [[ "$command" == "ports" || "$command" == "redis" ]]; then
            COMPREPLY=($(compgen -W "--running" -- "$cur"))
        else
            COMPREPLY=($(compgen -W "$projects" -- "$cur"))
        fi
        return
    fi

    # Complete --no-procs for resume at any later position
    if [[ "$command" == "resume" && "$cur" == --* ]]; then
        COMPREPLY=($(compgen -W "--no-procs --no-proc" -- "$cur"))
        return
    fi

    # Complete --existing flag for new at position 3
    if [[ $cword -eq 4 && "$command" == "new" ]]; then
        COMPREPLY=($(compgen -W "--existing" -- "$cur"))
        return
    fi

    # Complete additional flags for list at any position
    if [[ "$command" == "list" && "$cur" == --* ]]; then
        COMPREPLY=($(compgen -W "--pr --running --recent" -- "$cur"))
        return
    fi

    # Complete --running flag for ports at any position
    if [[ ("$command" == "ports" || "$command" == "redis") && "$cur" == --* ]]; then
        COMPREPLY=($(compgen -W "--running" -- "$cur"))
        return
    fi

    # Complete feature/branch name for resume and delete
    if [[ $cword -eq 3 ]] && [[ "$command" == "resume" || "$command" == "stop" || "$command" == "delete" ]]; then
        local project="${words[2]}"
        local project_path worktree_dir

        project_path=$(awk -v proj="$project" '
            /^  [a-zA-Z_-]+:$/ { current = $1; gsub(/:$/, "", current) }
            current == proj && $1 == "path:" {
                val = $0; sub(/^[^:]+:[ \t]*/, "", val); sub(/[ \t]*#.*$/, "", val); print val; exit
            }
        ' "$config_file" 2>/dev/null)
        project_path="${project_path/#\~/$HOME}"

        worktree_dir=$(awk -v proj="$project" '
            /^  [a-zA-Z_-]+:$/ { current = $1; gsub(/:$/, "", current) }
            current == proj && $1 == "worktree_dir:" {
                val = $0; sub(/^[^:]+:[ \t]*/, "", val); sub(/[ \t]*#.*$/, "", val); print val; exit
            }
        ' "$config_file" 2>/dev/null)
        worktree_dir="${worktree_dir/#\~/$HOME}"

        if [[ -n "$project_path" ]]; then
            local features
            features=$(git -C "$project_path" worktree list 2>/dev/null \
                | grep -v "^${project_path} " \
                | awk '{print $1}' \
                | while read -r p; do basename "$p"; done)
            # Include main if initialized (for resume/stop only)
            if [[ "$command" != "delete" && -f "$project_path/Procfile.workspace" ]]; then
                features="$features main"
            fi
            COMPREPLY=($(compgen -W "$features" -- "$cur"))
        fi
        return
    fi
}

complete -F _workspace_completions workspace
