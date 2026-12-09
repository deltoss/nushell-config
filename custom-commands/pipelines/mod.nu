use ../git-helpers.nu [repository-key repository-root]
use ../../tools/tui.nu [tui-picker]
use ./codepipeline.nu
use std/clip

const bindings_file = ($nu.data-dir | path join pipelines project-pipelines.json)

# Resolve folders by path segment, not by a string prefix alone.
def matching-binding [bindings: list, folder: string] {
  $bindings | where {|binding|
    $binding.folder == '' or $folder == $binding.folder or ($folder | str starts-with $"($binding.folder)/")
  } | sort-by --reverse {|binding| $binding.folder | str length } | get --optional 0
}

def load-bindings [] {
  if ($bindings_file | path exists) { open $bindings_file } else { {} }
}

def save-binding [project: string, binding: record] {
  let mappings = load-bindings
  let bindings = $mappings | get --optional $project | default [] | where folder != $binding.folder | append $binding
  let directory = $bindings_file | path dirname
  mkdir $directory
  let temporary = mktemp --tmpdir-path $directory '.project-pipelines.XXXXXX'
  try {
    $mappings | upsert $project $bindings | to json | save --force $temporary
    mv --force $temporary $bindings_file
  } finally {
    rm --force $temporary
  }
}

def choose-binding [folder: string, previous: any, names: list<string>] {
  let selection = codepipeline pick $previous.selection? $names
  if $selection == null { return null }
  # Don't offer a broader binding that the saved one would still shadow here.
  let folders = [$folder ($previous.folder? | default '')] | uniq
  let target = if ($folders | length) == 1 { $folders.0 } else {
    let scope = $folders | each {|value| {directory: ($value | default --empty 'Entire repository'), value: $value} }
      | tui-picker 'Remember these pipelines for' [directory]
    if $scope == null { return null }
    $scope.value
  }
  {folder: $target, provider: codepipeline, selection: $selection}
}

def pipeline-widget [folder: string, overview: record] {
  let columns = [Pipeline Status Started 'Run revision']
  $overview.rows
  | tui label --titlebar $"($overview.label) | ($folder | default --empty 'Repository')"
  | tui table --focus --columns $columns
  | tui label 'Enter: Details  b: Browse  Ctrl+R: Refresh  p: Reselect / context  q: Quit'
  | tui bind b {|state|
    let url = $state.selected.url?
    if $url != null { start $url | ignore }
  }
  | tui bind ctrl+r {|| {action: submit, selected: refresh} }
  | tui bind p {|| {action: submit, selected: reselect} }
}

def execution-details [row: record] {
  let ui = ($row.details
    | tui label --titlebar $"Latest execution | ($row.Pipeline)"
    | tui log --focus
    | tui bind esc {|| {action: quit} })
  if $row.commit? == null { return ($ui | tui label 'Esc/q: Back to pipelines') }

  let short = $row.commit | str substring 0..<6
  $ui
  | tui label $"y: Copy ($short)  Esc/q: Back to pipelines"
  | tui bind y {|| $short | clip copy52 }
}

def browse-overview [folder: string, overview: record] {
  loop {
    let result = pipeline-widget $folder $overview | tui run
    if $result.action != 'submit' { return null }
    match $result.selected {
      refresh => { return refresh }
      reselect => { return reselect }
      {details: _} => { execution-details $result.selected | tui run --dialog --size [84 22] | ignore }
      _ => { return null }
    }
  }
}

def project-context [] {
  let cwd = pwd | path expand --strict
  let root = try { repository-root } catch { $cwd }
  let project = try { repository-key } catch { $root }
  let relative = $cwd | path relative-to $root
  let folder = if $nu.os-info.name == 'windows' { $relative | str replace --all '\' '/' } else { $relative }
  let names = [($cwd | path basename) ($root | path basename) ($project | split row '/' | last)] | str lowercase | uniq
  {key: $project, folder: $folder, names: $names}
}

# Browse latest pipeline runs and source revisions for the current project.
# Remembers pipeline selections and their context in $nu.data-dir/pipelines/project-pipelines.json.
# Folder bindings inherit down the tree and override the repository default.
# Choose Search pipelines, then use / to filter. Space checks rows; Enter confirms them.
# In the dashboard, b opens the highlighted pipeline in the AWS console.
# Enter opens its latest execution. Esc returns to the list.
# In details, y copies six characters from the first Git commit SHA, when present.
# AWS CodePipeline uses your existing credentials and never writes to AWS.
@example 'Browse pipelines for the current checkout' { pipelines tui }
export def tui [--reselect # Pick pipelines again instead of opening the saved set
]: nothing -> nothing {
  let project = project-context
  let saved = load-bindings | get --optional $project.key | default []
  mut binding = matching-binding $saved $project.folder
  mut reselect = $reselect or $binding == null
  loop {
    if $reselect {
      let selected = choose-binding $project.folder $binding $project.names
      if $selected != null {
        save-binding $project.key $selected
        $binding = $selected
      }
      if $binding == null { return }
    }
    let overview = codepipeline overview $binding.selection
    let action = browse-overview $binding.folder $overview
    if $action == null { return }
    $reselect = $action == 'reselect'
  }
}