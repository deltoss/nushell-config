use ../../tools/tui.nu [tui-picker]

# Keep the picker available before credentials work. Refresh from AWS's CodePipeline endpoint list.
# https://docs.aws.amazon.com/general/latest/gr/codepipeline.html#codepipeline_region
const codepipeline_regions = [
  af-south-1
  ap-east-1 ap-northeast-1 ap-northeast-2 ap-northeast-3 ap-south-1 ap-south-2
  ap-southeast-1 ap-southeast-2 ap-southeast-3 ap-southeast-4 ap-southeast-5 ap-southeast-6
  ca-central-1
  eu-central-1 eu-central-2 eu-north-1 eu-south-1 eu-south-2 eu-west-1 eu-west-2 eu-west-3
  il-central-1 me-central-1 me-south-1 sa-east-1
  us-east-1 us-east-2 us-gov-east-1 us-gov-west-1 us-west-1 us-west-2
]

def aws-options [context: record] {
  let profile = if ($context.profile | is-empty) { [] } else { [--profile $context.profile] }
  let region = if ($context.region | is-empty) { [] } else { [--region $context.region] }
  [...$profile ...$region --no-cli-pager --no-cli-auto-prompt]
}

def aws-output [...args: string] {
  let result = ^aws ...$args | complete
  if $result.exit_code != 0 {
    error make {msg: ($result.stderr | str trim | default --empty $"AWS CLI exited with code ($result.exit_code)")}
  }
  $result.stdout
}

def aws-json [context: record, ...args: string] {
  aws-output ...$args ...[--output json ...(aws-options $context)] | from json
}

def checked-account [context: record] {
  let account = aws-json $context sts get-caller-identity | get Account
  if $context.account? != null and $account != $context.account {
    error make {msg: $"AWS credentials now point to account ($account), not ($context.account). Change AWS profile / region to continue."}
  }
  $account
}

def environment-region [] {
  $env.AWS_REGION? | default --empty ($env.AWS_DEFAULT_REGION? | default '')
}

def default-region [profile: string] {
  let context = {profile: $profile, region: ''}
  let result = ^aws configure get region ...(aws-options $context) | complete
  $result.stdout | str trim
}

def context-label [context: record] {
  let label = $"($context.profile | default --empty 'shell credentials') / ($context.region | default --empty 'no region')"
  if $context.account? == null { $label } else { $"($label) / ($context.account)" }
}

def choose-context [current: record] {
  let profiles = aws-output configure list-profiles ...[--no-cli-pager --no-cli-auto-prompt]
  let rows = $profiles | lines | compact --empty | each {|name| {profile: $name, value: $name} }
    | prepend {profile: 'Use shell credentials', value: ''}
  let selected = $rows | tui-picker 'AWS profiles' [profile]
  if $selected == null { return null }
  let preferred = if $selected.value == $current.profile and ($current.region | is-not-empty) {
    $current.region
  } else {
    default-region $selected.value | default --empty (environment-region)
  }
  let region = [$preferred ...$codepipeline_regions] | compact --empty | uniq
    | each {|name| {region: $name} }
    | tui-picker 'AWS regions' [region]
  if $region == null { return null }
  {profile: $selected.value, region: $region.region}
}

def discover-pipelines [context: record] {
  if ($context.region | is-empty) {
    return {pipelines: [], message: 'Choose an AWS profile and region first.'}
  }
  try {
    let account = checked-account $context
    let result = aws-json $context codepipeline list-pipelines
    {pipelines: $result.pipelines, account: $account}
  } catch {|error| {pipelines: [], message: $error.msg} }
}

# Pick pipelines in one AWS account and region. Return null on cancellation.
export def pick [saved: any, names: list<string>] {
  if (which '^aws' | is-empty) { error make {msg: 'Install AWS CLI v2 to browse AWS CodePipeline'} }
  mut context = if $saved != null { $saved } else {
    let region = environment-region
    # Passing --profile would change how the AWS CLI resolves shell credentials.
    {profile: '', region: (if $region == '' { default-region '' } else { $region })}
  }
  loop {
    let discovery = discover-pipelines $context
    let label = context-label ($context | upsert account $discovery.account?)
    let options = [{action: 'Change AWS profile / region', value: context}]
    let options = if ($discovery.pipelines | is-empty) { $options } else {
      $options | prepend {action: 'Search pipelines', value: search}
    }
    let action = if $discovery.message? != null {
      $options | tui-picker $label [action] --preview {|_| $discovery.message }
    } else {
      let title = if ($discovery.pipelines | is-empty) { $"No pipelines found | ($label)" } else { $label }
      $options | tui-picker $title [action]
    }
    if $action == null { return null }
    if $action.value == 'context' {
      let selected = choose-context $context
      if $selected != null { $context = $selected }
      continue
    }
    let choices = $discovery.pipelines | each {|pipeline|
      let suggested = ($pipeline.name | str lowercase) in $names
      {name: $pipeline.name, match: (if $suggested { 'Project name' } else { '' }), priority: (if $suggested { 0 } else { 1 })}
    } | sort-by --ignore-case priority name | tui-picker $"Select pipelines | ($label)" [name match] --multi
    if ($choices | is-empty) { return null }
    return ($context | merge {account: $discovery.account, pipelines: ($choices | get name)})
  }
}

def run-details [execution: any, revisions: list, started: any] {
  if $execution == null { return ['No execution history'] }
  let timestamp = if $started == null { [] } else {
    [$"Started \(UTC\): ($started | date to-timezone UTC | format date '%+')"]
  }
  let summary = $execution.statusSummary? | default '' | lines
  let sources = $revisions | each {|source|
    let action = $source.actionName? | default 'Source'
    let revision = $source.revisionId? | default 'No revision reported'
    let message = $source.revisionSummary? | default '' | lines
    [$"($action): ($revision)" ...$message]
  } | flatten
  [...$timestamp ...$summary ...($sources | default --empty ['No source revision reported'])]
}

def pipeline-row [name: string, context: record] {
  try {
    let response = aws-json $context codepipeline list-pipeline-executions ...[
      $"--pipeline-name=($name)" --no-paginate --cli-input-json '{"maxResults":1}'
    ]
    let execution = $response.pipelineExecutionSummaries | get --optional 0
    let revisions = $execution.sourceRevisions? | default []
    let ids = $revisions | get --optional revisionId | default [] | compact
    let commit = $ids | where {|id| $id =~ '(?i)^(?:[a-f0-9]{40}|[a-f0-9]{64})$' } | get --optional 0
    let started = if $execution.startTime? != null { $execution.startTime | into datetime }
    let local_started = if $started == null { '' } else {
      let format = $env.config.datetime_format.normal? | default '%Y-%m-%d %H:%M:%S'
      # Convert from the epoch so local time uses the offset on the run date.
      $started | into int | into datetime --timezone local | format date $format
    }
    {
      Pipeline: $name
      Status: ($execution.status? | default 'No runs')
      Started: $local_started
      'Run revision': ($ids | each {|id| $id | str substring 0..11 } | str join ', ')
      commit: $commit
      details: (run-details $execution $revisions $started)
    }
  } catch {|error|
    {Pipeline: $name, Status: 'Error', Started: '', 'Run revision': '', details: ($error.msg | lines)}
  }
}

def pipeline-url [name: string, region: string] {
  let host = match $region {
    $r if ($r | str starts-with 'cn-') => 'console.www.amazonaws.cn'
    $r if ($r | str starts-with 'us-gov-') => $"($r).console.amazonaws-us-gov.com"
    _ => $"($region).console.aws.amazon.com"
  }
  $"https://($host)/codesuite/codepipeline/pipelines/($name)/view?region=($region)"
}

def pipeline-rows [selection: record] {
  try {
    checked-account $selection | ignore
    $selection.pipelines | par-each --keep-order {|name|
      pipeline-row $name $selection | insert url (pipeline-url $name $selection.region)
    }
  } catch {|error|
    [{Pipeline: 'AWS context', Status: 'Error', Started: '', 'Run revision': '', details: ($error.msg | lines)}]
  }
}

# Return the context label and dashboard rows for a saved AWS selection.
export def overview [selection: record]: nothing -> record {
  {label: $"AWS CodePipeline | (context-label $selection)", rows: (pipeline-rows $selection)}
}