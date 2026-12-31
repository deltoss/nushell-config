# Convert paths, search hits and lists into Neovim arguments.
def "nvim args" [arg] {
  match $arg {
    {path: $path, line: $line} if ($line | is-not-empty) => {
      let line = ($line | into int)
      let column = ($arg.column? | default 1 | into int)
      [$"+call cursor\(($line),($column)\)" ($path | path expand)]
    }
    {path: $path} => [($path | path expand)]
    [..$items] => $items
    _ => [$arg]
  }
}

# Open paths, lists of arguments, or search hits at their source locations.
export def --wrapped main [...args] {
  if ($args | any {|arg|
    match $arg {
      null | {path: null} => true
      _ => false
    }
  }) {
    return
  } else {
    ^nvim ...($args | each --flatten {|arg| nvim args $arg })
  }
}

export alias v = main
export alias vim = main