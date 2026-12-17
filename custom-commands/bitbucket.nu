use ../tools/tui.nu [tui-picker]
use ./atlassian-helpers.nu [bitbucket-basic-token]

def bitbucket-headers [] {
  {
    accept: application/json
    authorization: $"Basic (bitbucket-basic-token)"
  }
}

def bitbucket-get [path: string, headers?: record] {
  http get --max-time 30sec --headers ($headers | default { bitbucket-headers }) $"https://api.bitbucket.org/2.0/($path)"
}

def bitbucket-pages [path: string, headers?: record] {
  let headers = $headers | default { bitbucket-headers }
  mut next = $path
  mut visited = []
  mut rows = []
  while ($next | is-not-empty) {
    if $next in $visited { error make {msg: "Bitbucket returned a repeated page URL"} }
    $visited ++= [$next]
    let page = bitbucket-get $next $headers
    $rows ++= $page.values
    $next = $page.next? | default '' | str replace --regex '^https://api\.bitbucket\.org/2\.0/' ''
  }
  $rows
}

# List accessible Bitbucket workspaces.
@example "List workspace names and slugs" {
  bitbucket get workspaces
}
export def "get workspaces" [] {
  bitbucket-pages "user/workspaces?pagelen=100"
    | each {|entry|
        {
          id: $entry.workspace.uuid
          slug: $entry.workspace.slug
          name: ($entry.workspace.name? | default $entry.workspace.slug)
        }
      }
}

# Choose a Bitbucket workspace, returning its record.
@example "Choose a workspace" {
  bitbucket select workspace
}
export def "select workspace" [] {
  let workspaces = get workspaces
  if ($workspaces | length) <= 1 {
    return ($workspaces | get --optional 0)
  }
  $workspaces | tui-picker "Select Bitbucket workspace" [name slug]
}

# Find repositories in a Bitbucket workspace.
@example "Find repositories whose names contain api" {
  bitbucket get repositories my-team api
}
export def "get repositories" [
  workspace?: string # Workspace name or slug
  query?: string # Optional query to filter results by repository name
] {
  let workspace = $workspace | default --empty (select workspace | get slug)
  let filter = if ($query | is-not-empty) {
    "&q=" + ($"name~\"($query)\"" | url encode)
  } else {
    ""
  }

  bitbucket-pages $"repositories/($workspace | url encode)?role=contributor&pagelen=100($filter)"
    | select name slug
}

# Fetch your authored Bitbucket pull requests.
@example "Fetch PRs from a workspace" {
  bitbucket get pull-requests --workspace my-team
}
export def "get pull-requests" [
  --workspace: string # Workspace slug; choose interactively when omitted
] {
  get pull-request-page --workspace $workspace | get rows
}

# Fetch one page of authored pull requests and its continuation URL.
export def "get pull-request-page" [--workspace: string, --cursor: string, --query: string = ''] {
  let headers = bitbucket-headers
  let path = if $cursor == null {
    let workspace = $workspace | default --empty { select workspace | get --optional slug }
    if ($workspace | is-empty) { return {rows: [], next: null} }
    let user_id = bitbucket-get user $headers | get uuid | url encode
    let slug = $workspace | url encode
    let states = "state=OPEN&state=MERGED&state=DECLINED&state=SUPERSEDED"
    let filter = if ($query | is-empty) { '' } else {
      "&q=" + ($"title ~ ($query | to json --raw)" | url encode)
    }
    $"workspaces/($slug)/pullrequests/($user_id)?($states)&pagelen=20&sort=-updated_on($filter)"
  } else {
    $cursor | str replace --regex '^https://api\.bitbucket\.org/2\.0/' ''
  }

  let page = bitbucket-get $path $headers
  let rows = $page.values | each {|pr|
    let repository = $pr.destination.repository.full_name
    {
      key: $"($repository)#($pr.id)"
      repository: $repository
      title: $pr.title
      state: (if $pr.state == "OPEN" and $pr.draft? == true { "DRAFT" } else { $pr.state })
      role: Author
      author: $pr.author.display_name
      url: $pr.links.html.href
      updated: ($pr.updated_on | into datetime)
    }
  }
  {rows: $rows, next: $page.next?}
}

# Get repository and branch details from a Bitbucket PR URL.
@example "Inspect a Bitbucket PR" {
  bitbucket pr-info https://bitbucket.org/my-team/my-repo/pull-requests/123
}
export def pr-info [pr_url: string] {
  let parsed = $pr_url
    | parse --regex 'bitbucket\.org/(?<workspace>[^/]+)/(?<repository>[^/]+)/pull-requests/(?<id>\d+)'
    | get --optional 0
  if ($parsed | is-empty) {
    error make {msg: $"Not a recognizable Bitbucket PR URL: ($pr_url)"}
  }

  let pr = bitbucket-get $"repositories/($parsed.workspace)/($parsed.repository)/pullrequests/($parsed.id)"
  if $pr.source.repository.full_name != $pr.destination.repository.full_name {
    error make {msg: "pr review doesn't support pull requests raised from a fork yet"}
  }

  {
    repository: $parsed.repository
    id: $parsed.id
    title: $pr.title
    source_branch: $pr.source.branch.name
    dest_branch: $pr.destination.branch.name
    clone_url: $"git@ssh.bitbucket.org:($parsed.workspace)/($parsed.repository).git"
  }
}