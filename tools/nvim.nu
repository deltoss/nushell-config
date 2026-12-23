# Convert a path, search hit, or list into Neovim arguments.
def "nvim args" [arg: any] {
  match ($arg | describe) {
    $kind if $kind =~ '^record' => {
      let path = ($arg.path | path expand)
      if ($arg.line? | is-empty) { return [$path] }
      let line = ($arg.line | into int)
      let column = ($arg.column? | default 1 | into int)
      [$"+call cursor\(($line),($column)\)" $path]
    }
    $kind if $kind =~ '^list' => $arg
    _ => [$arg]
  }
}

# Open paths, lists of arguments, or search hits at their source locations.
export def --wrapped main [...args] {
  if ($args | any {|arg| $arg == null}) {
    return
  } else {
    ^nvim ...($args | each {|arg| nvim args $arg } | flatten)
  }
}

export alias v = main
export alias vim = main