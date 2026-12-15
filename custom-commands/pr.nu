use std/log
use ./git-helpers.nu [ repo-info, pr-reviews-folder ]
use ./git.nu
use ./worktree-apps.nu
use ./bitbucket.nu [pr-info "get pull-requests" "get pull-request-page" "select workspace"]
use ../tools/tui.nu [tui-link-actions]
use ./atlassian-pager.nu [browse-pages]

# List your authored Bitbucket pull requests.
@example "List PRs in a workspace" {
  pr list --workspace my-team
}
export def list [
  --workspace: string # Workspace slug; choose interactively when omitted
] {
  get pull-requests --workspace $workspace
}

# Build a pull request widget for composition.
@example "Compose an interactive PR widget" {
  pr widget | tui run
}
export def widget [
  --workspace: string # Workspace slug; choose interactively when omitted
] {
  list --workspace $workspace | pr-page-widget
}

def pr-page-widget [--server-search] {
  let columns = [State Display]
  # Keep raw fields for copy/browse alongside display labels.
  $in | each {|pr|
    { ...$pr, State: $pr.state, Display: $"👤 ($pr.title)" }
  }
  | if $server_search { $in } else { tui search --id pr-query --bind / --fuzzy --columns $columns }
  | tui table --id pr-rows --focus --multi --columns $columns
  | tui-link-actions
}

# Browse your Bitbucket pull requests interactively. Use [ or , to go back and ] or . to go forward.
# / searches PR titles on Bitbucket and returns to page 1. Unmark PRs before paging or searching.
@example "Open the PR browser for a workspace" {
  pr tui --workspace my-team
}
export def tui [
  --workspace: string # Workspace slug; choose interactively when omitted
] {
  let workspace = $workspace | default --empty { select workspace | get --optional slug }
  if ($workspace | is-empty) { return }
  browse-pages "Pull requests" 'Search Bitbucket PR titles' {|cursor, query, _|
    let page = get pull-request-page --workspace $workspace --cursor $cursor --query $query
    {ui: ($page.rows | pr-page-widget --server-search), next: $page.next}
  }
}

def resolve-dest-branch [dest_branch?: string] {
  $dest_branch | default {
    git select branch | if ($in | is-not-empty) {
      get branch | str replace '^origin\/' ''
    }
  }
}

# Build the URL for opening a pull request from the current branch.
@example "Get a PR creation URL targeting main" {
  pr url main
}
export def url [
  dest_branch?: string # Destination branch to create a pull request for
  repo_info?: record # The repo information
] {
  let repo = $repo_info | default { repo-info }
  let src_branch = $repo.branch
  let dest = resolve-dest-branch $dest_branch

  if ($dest | is-empty) {
    log info "Destination branch not selected. Quitting..."
    return null
  }

  match $repo.type {
    "GitHub" => {
      $"https://github.com/($repo.organization)/($repo.repository)/compare/($src_branch)...($dest)?expand=1"
    },
    "BitBucketCloud" => {
      $"https://bitbucket.org/($repo.organization)/($repo.repository)/pull-requests/new?source=($src_branch)&dest=($dest)"
    },
    _ => null
  }
}

# One bare clone is shared by every PR worktree of that repo.
def ensure-bare-clone [bare_dir: string, clone_url: string] {
  if ($bare_dir | path exists) {
    return
  }

  print $"(ansi green)Cloning ($clone_url) into ($bare_dir)...(ansi reset)"
  mkdir ($bare_dir | path dirname)
  ^git clone --bare $clone_url $bare_dir
  # Bare clones have no fetch refspec; add the standard one so
  # `git fetch` maintains refs/remotes/origin/* like a normal clone
  ^git -C $bare_dir config remote.origin.fetch "+refs/heads/*:refs/remotes/origin/*"
}

def slugify [text: string] {
  $text
    | str lowercase
    | str replace --all --regex '[^a-z0-9]+' '-'
    | str substring 0..49
    | str trim --char '-'
}

# Reuse the checkout even if the PR title changes.
def pr-target-dir [repo_dir: string, pr_id: string, title: string] {
  let existing = if ($repo_dir | path exists) {
    ls --short-names $repo_dir
      | where type == dir and ($it.name | str starts-with $"($pr_id)-")
      | get name
      | each {|name| $repo_dir | path join $name }
  } else {
    []
  }

  $existing | get --optional 0 | default ($repo_dir | path join $"($pr_id)-(slugify $title)")
}

def ensure-worktree [bare_dir: string, target_dir: string, branch: string] {
  if ($target_dir | path exists) {
    return
  }

  ^git -C $bare_dir worktree add $target_dir -B $branch $"origin/($branch)"
}

def available-review-modes [] { worktree-apps available-modes }

def open-hunk-pane [dest_branch: string, worktree: string] {
  let command = worktree-apps launch-command "hunk" $"origin/($dest_branch)"

  if ($env.ZELLIJ? | is-not-empty) {
    (^zellij action new-pane
      --cwd $worktree --stacked --no-focus --close-on-exit --name hunk
      -- ...$command) | ignore
  } else {
    run-external ($command | first) ...($command | skip 1)
  }
}

# Open review tools for the current branch against a destination branch.
@example "Review the current branch against main" {
  pr self-review main
}
export def self-review [dest_branch: string] {
  let worktree = (^git rev-parse --show-toplevel | str trim)
  ^git fetch origin $dest_branch

  if ($env.ZELLIJ? | is-not-empty) {
    let command = worktree-apps launch-command "nvim" $"origin/($dest_branch)"
    (^zellij action new-pane
      --cwd $worktree --stacked --no-focus --close-on-exit --name nvim
      -- ...$command) | ignore
  }

  open-hunk-pane $dest_branch $worktree

  if ($env.ZELLIJ? | is-not-empty) {
    (^zellij action new-pane
      --cwd $worktree --stacked --no-focus --close-on-exit --name pi
      -- $nu.current-exe --env-config $nu.env-path -c 'exec pi "/skill:hunk-self-review"') | ignore
  } else {
    ^pi "/skill:hunk-self-review"
  }
}

# Check out a Bitbucket pull request and open review tools.
#
# Reuses an existing checkout when reviewing the same PR again.
@example "Review a Bitbucket PR" {
  pr review https://bitbucket.org/my-team/my-repo/pull-requests/123
}
export def --env review [
  pr_url: string # Pull request URL, e.g. https://bitbucket.org/<workspace>/<repo>/pull-requests/<id>
  --mode: list<string>@available-review-modes # Diff tools to open after checkout. Prompts when omitted
] {
  log info $"Fetching ($pr_url)..."
  let pr = pr-info $pr_url

  let repo_dir = pr-reviews-folder | path join $pr.repository
  let bare_dir = $repo_dir | path join ".bare"
  let target_dir = pr-target-dir $repo_dir $pr.id $pr.title

  ensure-bare-clone $bare_dir $pr.clone_url

  print $"(ansi green)Fetching latest '($pr.source_branch)' and '($pr.dest_branch)'...(ansi reset)"
  ^git -C $bare_dir fetch origin $pr.source_branch $pr.dest_branch

  ensure-worktree $bare_dir $target_dir $pr.source_branch
  cd $target_dir
  ^git reset --hard $"origin/($pr.source_branch)"

  print $"(ansi green)PR #($pr.id) checked out: ($pr.source_branch) -> ($pr.dest_branch)(ansi reset)"
  print $"(ansi green)Worktree: ($target_dir)(ansi reset)"

  worktree-apps launch $"origin/($pr.dest_branch)" $target_dir $mode
}

# Open the browser to create a pull request for the current branch.
#
# Runs pre-pr-raise handlers with the URL and destination branch. Returning false cancels the page.
@example "Create a PR targeting main" {
  pr main
}
export def main [dest_branch?: string]: nothing -> nothing {
  let resolved_dest = resolve-dest-branch $dest_branch
  if ($resolved_dest | is-empty) {
    log info "Destination branch not selected. Quitting..."
    return
  }

  let $url = (url $resolved_dest)
  if ($url | is-empty) {
    return
  }
  let hooks = $env.hooks?.pre-pr-raise? | default [] | append []
  for hook in $hooks {
    if (do $hook $url $resolved_dest) == false {
      log info "PR raise cancelled by pre-pr-raise hook."
      return
    }
  }
  start $url
}