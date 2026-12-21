#!/bin/sh
# Run a command inside the selected product tree (PRODUCT_ROOT, or this
# worktree when unset), so a product test never silently uses the checkout
# when another revision was selected.
#
# usage: quality/scripts/run-product.sh COMMAND [ARGS...]
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$here/../.." && pwd)
product=${PRODUCT_ROOT:-$repo}
cd "$product"
exec "$@"
