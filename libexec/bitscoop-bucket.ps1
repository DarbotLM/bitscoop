# Usage: bitscoop bucket add|list|known|rm [<args>]
# Summary: Manage BitScoop buckets
# Help: Add, list or remove buckets.
#
# Buckets are repositories of apps available to install. BitScoop comes with
# a default bucket, but you can also add buckets that you or others have
# published.
#
# To add a bucket:
#     bitscoop bucket add <name> [<repo>]
#
# e.g.:
#     bitscoop bucket add extras https://github.com/ScoopInstaller/Extras.git
#
# Since the 'extras' bucket is known to BitScoop, this can be shortened to:
#     bitscoop bucket add extras
#
# To list all known buckets, use:
#     bitscoop bucket known
param($cmd, $name, $repo)

if (get_config USE_SQLITE_CACHE) {
    . "$PSScriptRoot\..\lib\manifest.ps1"
    . "$PSScriptRoot\..\lib\database.ps1"
}

$usage_add = 'usage: bitscoop bucket add <name> [<repo>]'
$usage_rm = 'usage: bitscoop bucket rm <name>'

switch ($cmd) {
    'add' {
        if (!$name) {
            error '<name> missing'
            $usage_add
            exit 1
        }
        if (!$repo) {
            $repo = known_bucket_repo $name
            if (!$repo) {
                error "Unknown bucket '$name'. Try specifying <repo>."
                $usage_add
                exit 1
            }
        }
        $status = add_bucket $name $repo
        exit $status
    }
    'rm' {
        if (!$name) {
            error '<name> missing'
            $usage_rm
            exit 1
        }
        $status = rm_bucket $name
        exit $status
    }
    'list' {
        $buckets = list_buckets
        if (!$buckets.Length) {
            warn "No bucket found. Please run 'bitscoop bucket add main' to add the default 'main' bucket."
            exit 2
        } else {
            $buckets
            exit 0
        }
    }
    'known' {
        known_buckets
        exit 0
    }
    default {
        error "bitscoop bucket: cmd '$cmd' not supported"
        my_usage
        exit 1
    }
}
