#compdef workspace

_workspace() {
    local config_file="$HOME/.workspaces.yml"
    local commands=(
        'new:Create a new workspace (new branch off master)'
        'pull:Pull a remote branch into a new workspace'
        'resume:Resume workspace(s) (--all for everything)'
        'stop:Stop workspace(s) without deleting'
        'snapshot:Save the open sessions (and their Claude sessions) before a restart'
        'procs:Start/stop/restart the Procfile processes (tmux stays up)'
        'delete:Delete a workspace'
        'info:Show info about the current workspace'
        'list:List all workspaces'
        'ports:Show all port and Redis allocations (--running for active only)'
        'caddy-sync:Regenerate Caddy hostname snippets from the worktrees on disk'
        'install-hooks:Install Claude Code hooks so list can show agent status'
    )

    _arguments -C \
        '1:command:->command' \
        '*:args:->args' \
        && return

    case "$state" in
        command)
            _describe 'command' commands
            ;;
        args)
            local command="${words[2]}"
            case "$command" in
                resume)
                    # Complete --all or project name at position 2
                    if [[ $CURRENT -eq 3 ]]; then
                        local projects
                        projects=($(awk '/^  [a-zA-Z_-]+:$/ { proj = $1; gsub(/:$/, "", proj); print proj }' "$config_file" 2>/dev/null))
                        local options=("--all:Resume all workspaces" "--snapshot:Reopen what 'workspace snapshot' saved" "--no-procs:Don't start the Procfile processes" "${(@)projects}")
                        _describe 'project or flag' options
                        return
                    fi
                    # After the feature: --no-procs
                    if [[ $CURRENT -ge 5 ]]; then
                        local flags=('--no-procs:Build the tmux session but do not start the processes')
                        _describe 'flag' flags
                        return
                    fi
                    ;;
                list)
                    local flags=('--pr:Show PR status' '--running:Show only active workspaces' '--recent:Sort by last active across projects')
                    local projects
                    projects=($(awk '/^  [a-zA-Z_-]+:$/ { proj = $1; gsub(/:$/, "", proj); print proj }' "$config_file" 2>/dev/null))
                    local options=("${(@)flags}" "${(@)projects}")
                    _describe 'project or flag' options
                    return
                    ;;
                procs)
                    # workspace procs <project> [feature...] <action>
                    # After the project: offer the actions plus any feature
                    # not already typed, until an action has been given.
                    if (( CURRENT > 3 )); then   # CURRENT 3 = project, handled below
                        local w
                        for w in "${(@)words[4,CURRENT-1]}"; do
                            [[ "$w" == (start|stop|restart) ]] && return
                        done
                        local actions=('start:Start the processes' 'stop:Stop the processes' 'restart:Stop then start (re-reads .env)')
                        _describe 'action' actions

                        local project="${words[3]}" project_path
                        project_path=$(awk -v proj="$project" '
                            /^  [a-zA-Z_-]+:$/ { current = $1; gsub(/:$/, "", current) }
                            current == proj && $1 == "path:" {
                                val = $0; sub(/^[^:]+:[ \t]*/, "", val); sub(/[ \t]*#.*$/, "", val); print val; exit
                            }
                        ' "$config_file" 2>/dev/null)
                        project_path="${project_path/#\~/$HOME}"
                        [[ -z "$project_path" ]] && return
                        local features
                        features=($(git -C "$project_path" worktree list 2>/dev/null \
                            | grep -v "^${project_path} " \
                            | awk '{print $1}' \
                            | while read -r p; do basename "$p"; done))
                        [[ -f "$project_path/Procfile.workspace" ]] && features+=("main")
                        features=(${features:|words})   # drop ones already typed
                        _describe 'feature' features
                        return
                    fi
                    ;;
                ports|redis)
                    local flags=('--running:Show only active workspaces')
                    _describe 'flag' flags
                    return
                    ;;
            esac

            # Fall through to project completion at position 2
            if [[ $CURRENT -eq 3 ]]; then
                local projects
                projects=($(awk '/^  [a-zA-Z_-]+:$/ { proj = $1; gsub(/:$/, "", proj); print proj }' "$config_file" 2>/dev/null))
                _describe 'project' projects
                return
            fi

            # Flag completion for new at position 4
            if [[ $CURRENT -eq 5 && "$command" == "new" ]]; then
                local flags=('--existing:Reuse an existing local branch')
                _describe 'flag' flags
                return
            fi

            # Feature completion at position 3
            if [[ $CURRENT -eq 4 && ("$command" == "resume" || "$command" == "stop" || "$command" == "delete") ]]; then
                local project="${words[3]}"
                local project_path

                project_path=$(awk -v proj="$project" '
                    /^  [a-zA-Z_-]+:$/ { current = $1; gsub(/:$/, "", current) }
                    current == proj && $1 == "path:" {
                        val = $0; sub(/^[^:]+:[ \t]*/, "", val); sub(/[ \t]*#.*$/, "", val); print val; exit
                    }
                ' "$config_file" 2>/dev/null)
                project_path="${project_path/#\~/$HOME}"

                if [[ -n "$project_path" ]]; then
                    local features
                    features=($(git -C "$project_path" worktree list 2>/dev/null \
                        | grep -v "^${project_path} " \
                        | awk '{print $1}' \
                        | while read -r p; do basename "$p"; done))
                    # Include main if initialized
                    if [[ "$command" != "delete" && -f "$project_path/Procfile.workspace" ]]; then
                        features+=("main")
                    fi
                    _describe 'feature' features
                fi
            fi
            ;;
    esac
}

_workspace "$@"
