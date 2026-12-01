# Browse Jira tickets or Bitbucket PRs. The results table is the only focusable widget.
export def browse-pages [
  title: string
  search_title: string
  load: closure # Receives cursor (null for page 1), query and sort name; returns {ui, next}.
  --sorts: list<string> = [] # Sort names in cycle order; omit to disable s.
] {
  let sort_hint = if ($sorts | is-empty) { '' } else { '  s: Sort' }
  let hint = '[/,: Prev  ]/.: Next  /: Search' + $sort_hint + '  Space: Mark (unmark first)  y/Y: Copy  b: Browse  q: Quit'
  mut query = ''
  mut sort_index = 0
  mut pages = [(do $load null $query ($sorts | first))]
  mut index = 0
  mut message = ''
  let bindings = [[key action]; ['[' previous] [',' previous] [']' next] ['.' next] ['/' search]]
  let bindings = if ($sorts | is-empty) { $bindings } else { $bindings | append {key: s, action: sort} }

  loop {
    let page = $pages | get $index
    let has_previous = $index > 0
    let has_next = $page.next | is-not-empty
    let progress = if $has_next { 'More pages' } else { 'Last page' }
    let sort_name = $sorts | get --optional $sort_index
    let sort = if $sort_name == null { '' } else { $" [($sort_name)]" }
    let search = if ($query | is-empty) { '' } else { $" | Search: ($query)" }
    let ui = ($page.ui
      | tui label --titlebar $"($title)($sort) | Page ($index + 1) | ($progress)($search)"
      | tui label --status ($message | default --empty $hint))
    let result = ($bindings | reduce --fold $ui {|binding, ui|
      let action = $binding.action
      $ui | tui bind $binding.key {|state|
        # Checks belong to row positions, so don't replace the rows while any are checked.
        let table = $state.values | get $state.focused
        if ($table.checked | is-not-empty) { return }
        if ($action == previous and not $has_previous) or ($action == next and not $has_next) { return }
        {action: submit, selected: {pager_action: $action}}
      }
    } | tui run)
    if $result.action != 'submit' { return }
    let action = match $result.selected {
      {pager_action: $action} => { $action }
      _ => { continue }
    }
    let next_query = if $action == search {
      let input = (tui textbox --id query --title $search_title --value $query --focus
        | tui label --status 'Enter: Apply  Ctrl+C: Cancel  Empty: Clear'
        | tui run --dialog --size [64 7])
      if $input.action != 'submit' { continue }
      $input.values.query | str trim
    } else { $query }
    let next_sort = if $action == sort { ($sort_index + 1) mod ($sorts | length) } else { $sort_index }
    let reset = $action in [search sort]
    let target = match $action {
      previous => { $index - 1 }
      next => { $index + 1 }
      _ => { 0 }
    }
    $message = ''
    if not $reset and $target < ($pages | length) {
      $index = $target
      continue
    }

    # Commit a new query or sort only after Jira or Bitbucket accepts it.
    let cursor = if $reset { null } else { $page.next }
    let loaded = try {
      {page: (do $load $cursor $next_query ($sorts | get --optional $next_sort))}
    } catch {|error|
      {error: $error.msg}
    }
    if $loaded.error? != null {
      $message = $loaded.error
      continue
    }
    $pages = if $reset { [$loaded.page] } else { $pages | append $loaded.page }
    $query = $next_query
    $sort_index = $next_sort
    $index = $target
  }
}