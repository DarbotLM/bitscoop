# Usage: bitscoop alias <subcommand> [options] [<args>]
# Summary: Manage bitscoop aliases
# Help: Available subcommands: add, rm, list.
#
# Aliases are custom BitScoop subcommands that can be created to make common tasks easier.
#
# To add an alias:
#
#     bitscoop alias add <name> <command> [<description>]
#
# e.g.,
#
#     bitscoop alias add rm 'bitscoop uninstall $args[0]' 'Uninstall an app'
#     bitscoop alias add upgrade 'bitscoop update *' 'Update all apps, just like "brew" or "apt"'
#
# To remove an alias:
#
#     bitscoop alias rm <name>
#
# To list all aliases:
#
#     bitscoop alias list [-v|--verbose]
#
# Options:
#   -v, --verbose  Show alias description and table headers (works only for "list")

param($SubCommand)

. "$PSScriptRoot\..\lib\getopt.ps1"

$SubCommands = @('add', 'rm', 'list')
if ($SubCommand -notin $SubCommands) {
    if (!$SubCommand) {
        error '<subcommand> missing'
    } else {
        error "'$SubCommand' is not one of available subcommands: $($SubCommands -join ', ')"
    }
    my_usage
    exit 1
}

$opt, $other, $err = getopt $Args 'v' 'verbose'
if ($err) { error "bitscoop alias: $err"; exit 1 }

$name, $command, $description = $other
$verbose = $opt.v -or $opt.verbose

switch ($SubCommand) {
    'add' {
        if (!$name -or !$command) {
            error "<name> and <command> must be specified for subcommand 'add'"
            exit 1
        }
        add_alias $name $command $description
    }
    'rm' {
        if (!$name) {
            error "<name> must be specified for subcommand 'rm'"
            exit 1
        }
        rm_alias $name
    }
    'list' {
        list_aliases $verbose
    }
}

exit 0
