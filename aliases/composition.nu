# Pick a value or record using fzf.
export alias F = fzf

# Find a line of text and return the matching path, line, column and text.
# On cancellation, return the same record shape with null fields.
@example "Open a matching file at the selected line and column" { nvim (G) }
@example "Get the path of a grep match" { G | get path }
export def G []: oneof<string, nothing> -> record<path: oneof<string, nothing>, line: oneof<int, nothing>, column: oneof<int, nothing>, text: oneof<string, nothing>> {
  $in
  | search grep
  | get --optional selections.0
  | default {path: null, line: null, column: null, text: null}
}

# Find a directory under the current directory and return its path.
@example "Change to a selected directory" { cd (D) }
export def D [] {
  let result = (^fd --type d | ^fzf --header "Find - Directories" --preview $env.FZF_CUSTOM_PREVIEW | complete)
  match $result.exit_code {
    0 => ($result.stdout | lines | first)
    1 | 130 => null
    _ => { error make {msg: $"Directory picker failed: ($result.stderr | str trim)"} }
  }
}

# Pick an existing Git branch and return its name.
@example "Switch to a selected branch" { git switch (B) }
export def B [] {
  git select branch | get --optional branch
}

# Pick a Git commit and return its hash.
export alias C = git select commit

# Find a file or directory on the system and return its path.
@example "Open a file found anywhere on the system" { nvim (E) }
export def E [] {
  $in | search everything | get --optional selections.0
}