#!/usr/bin/env bash

set -euo pipefail

LINK_REACT=false
LINK_SOLID=false
TARGET_ROOT=""

while [[ $# -gt 0 ]]; do
    case $1 in
        --react)
            LINK_REACT=true
            shift
            ;;
        --solid)
            LINK_SOLID=true
            shift
            ;;
        *)
            TARGET_ROOT="$1"
            shift
            ;;
    esac
done

if [ -z "$TARGET_ROOT" ]; then
    echo "Usage: $0 <target-project-root> [--react] [--solid]"
    echo "Example: $0 /path/to/your/project"
    echo "Example: $0 /path/to/your/project --solid"
    echo "Example: $0 /path/to/your/project --react"
    echo ""
    echo "This script links OpenTUI dev packages into Bun's cache directory."
    echo "All workspace packages will automatically resolve through the cache."
    echo ""
    echo "Options:"
    echo "  --react    Also link @opentui/react and React dependencies"
    echo "  --solid    Also link @opentui/solid and solid-js"
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OPENTUI_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
NODE_MODULES_DIR="$TARGET_ROOT/node_modules"

if [ ! -d "$TARGET_ROOT" ]; then
    echo "Error: Target project root directory does not exist: $TARGET_ROOT"
    exit 1
fi

if [ ! -d "$NODE_MODULES_DIR" ]; then
    echo "Error: node_modules directory does not exist: $NODE_MODULES_DIR"
    echo "Please run 'bun install' in the target project first."
    exit 1
fi

# Detect mode based on presence of .bun folder
if [ -d "$NODE_MODULES_DIR/.bun" ]; then
    MODE="workspace"
else
    MODE="regular"
fi

echo "Linking OpenTUI dev packages from: $OPENTUI_ROOT"
if [ "$MODE" = "workspace" ]; then
    echo "To Bun cache in: $NODE_MODULES_DIR/.bun"
fi
echo

# Helper function to link a package in Bun cache
link_in_bun_cache() {
    local package_pattern="$1"
    local package_name="$2"
    local source_path="$3"

    local cache_dirs
    cache_dirs=$(find "$NODE_MODULES_DIR/.bun" -maxdepth 1 -type d -name "$package_pattern" 2> /dev/null)

    if [ -z "$cache_dirs" ]; then
        echo "⚠ Warning: No Bun cache found for $package_name"
        return 0
    fi

    echo "$cache_dirs" | while read -r cache_dir; do
        if [ -n "$cache_dir" ] && [ -d "$cache_dir" ]; then
            local target_dir="$cache_dir/node_modules/$package_name"
            local target_parent
            target_parent=$(dirname "$target_dir")

            if [ -e "$target_dir" ] || [ -L "$target_dir" ]; then
                rm -rf "$target_dir"
            fi

            mkdir -p "$target_parent"

            ln -s "$source_path" "$target_dir"
            echo "  ✓ Linked $package_name in $(basename "$cache_dir")"
        fi
    done
}

# Helper function to link a package directly (regular mode)
# For opentui packages, links individual items to avoid broken node_modules symlinks
link_regular() {
    local package_name="$1"
    local source_path="$2"
    local target_dir="$NODE_MODULES_DIR/$package_name"
    local target_parent
    target_parent=$(dirname "$target_dir")
    local use_proxy_dir=false

    if [ -d "$source_path/dist" ] && [ -f "$source_path/dist/package.json" ]; then
        source_path="$source_path/dist"
        use_proxy_dir=true
    fi

    if [ -e "$target_dir" ] || [ -L "$target_dir" ]; then
        rm -rf "$target_dir"
    fi

    mkdir -p "$target_parent"

    if [ "$use_proxy_dir" = true ]; then
        mkdir -p "$target_dir"
        cp -R "$source_path"/. "$target_dir/"
        ln -s "$NODE_MODULES_DIR" "$target_dir/node_modules"
    else
        local resolved_source
        resolved_source=$(readlink -f "$source_path")
        ln -s "$resolved_source" "$target_dir"
    fi

    echo "  ✓ Linked $package_name"
}

# Determine which link function to use
link_package() {
    local package_pattern="$1"
    local package_name="$2"
    local source_path="$3"

    if [ "$MODE" = "workspace" ]; then
        link_in_bun_cache "$package_pattern" "$package_name" "$source_path"
    else
        link_regular "$package_name" "$source_path"
    fi
}

# Always link @opentui/core
echo "Linking @opentui/core..."
link_package "@opentui+core@*" "@opentui/core" "$OPENTUI_ROOT/packages/core"

# Link platform-specific package
PLATFORM=$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m)
if [ "$PLATFORM" = "linux-x86_64" ]; then
    PLATFORM="linux-x64"
elif [ "$PLATFORM" = "darwin-x86_64" ]; then
    PLATFORM="darwin-x64"
elif [ "$PLATFORM" = "darwin-arm64" ]; then
    PLATFORM="darwin-arm64"
fi

echo "Linking @opentui/core-$PLATFORM..."
if [ "$MODE" = "regular" ] && [ -d "$NODE_MODULES_DIR/@opentui/core-$PLATFORM" ]; then
    echo "  - Using target's existing @opentui/core-$PLATFORM"
else
    if [ -d "$OPENTUI_ROOT/packages/core/node_modules/@opentui/core-$PLATFORM" ]; then
        link_package "@opentui+core-$PLATFORM@*" "@opentui/core-$PLATFORM" "$OPENTUI_ROOT/packages/core/node_modules/@opentui/core-$PLATFORM"
    elif [ -d "$OPENTUI_ROOT/node_modules/@opentui/core-$PLATFORM" ]; then
        link_package "@opentui+core-$PLATFORM@*" "@opentui/core-$PLATFORM" "$OPENTUI_ROOT/node_modules/@opentui/core-$PLATFORM"
    else
        echo "⚠ Warning: @opentui/core-$PLATFORM not found in OpenTUI node_modules"
    fi
fi

# Link yoga-layout (required by core)
echo "Linking yoga-layout..."
if [ "$MODE" = "regular" ] && [ -d "$NODE_MODULES_DIR/yoga-layout" ]; then
    echo "  - Using target's existing yoga-layout"
else
    if [ -d "$OPENTUI_ROOT/node_modules/yoga-layout" ]; then
        link_package "yoga-layout@*" "yoga-layout" "$OPENTUI_ROOT/node_modules/yoga-layout"
    elif [ -d "$OPENTUI_ROOT/packages/core/node_modules/yoga-layout" ]; then
        link_package "yoga-layout@*" "yoga-layout" "$OPENTUI_ROOT/packages/core/node_modules/yoga-layout"
    else
        echo "⚠ Warning: yoga-layout not found in OpenTUI node_modules"
    fi
fi

# Link web-tree-sitter (required by core)
echo "Linking web-tree-sitter..."
if [ "$MODE" = "regular" ] && [ -d "$NODE_MODULES_DIR/web-tree-sitter" ]; then
    echo "  - Using target's existing web-tree-sitter"
else
    if [ -d "$OPENTUI_ROOT/node_modules/web-tree-sitter" ]; then
        link_package "web-tree-sitter@*" "web-tree-sitter" "$OPENTUI_ROOT/node_modules/web-tree-sitter"
    elif [ -d "$OPENTUI_ROOT/packages/core/node_modules/web-tree-sitter" ]; then
        link_package "web-tree-sitter@*" "web-tree-sitter" "$OPENTUI_ROOT/packages/core/node_modules/web-tree-sitter"
    else
        echo "⚠ Warning: web-tree-sitter not found in OpenTUI node_modules"
    fi
fi

# Link @opentui/solid if requested
if [ "$LINK_SOLID" = true ]; then
    echo "Linking @opentui/solid..."
    link_package "@opentui+solid@*" "@opentui/solid" "$OPENTUI_ROOT/packages/solid"

    # Link solid-js
    echo "Linking solid-js..."
    if [ "$MODE" = "regular" ] && [ -d "$NODE_MODULES_DIR/solid-js" ]; then
        echo "  - Using target's existing solid-js"
    else
        if [ -d "$OPENTUI_ROOT/node_modules/solid-js" ]; then
            link_package "solid-js@*" "solid-js" "$OPENTUI_ROOT/node_modules/solid-js"
        elif [ -d "$OPENTUI_ROOT/packages/solid/node_modules/solid-js" ]; then
            link_package "solid-js@*" "solid-js" "$OPENTUI_ROOT/packages/solid/node_modules/solid-js"
        else
            echo "⚠ Warning: solid-js not found in OpenTUI node_modules"
        fi
    fi
fi

# Link @opentui/react if requested
if [ "$LINK_REACT" = true ]; then
    echo "Linking @opentui/react..."
    link_package "@opentui+react@*" "@opentui/react" "$OPENTUI_ROOT/packages/react"

    # Link react dependencies
    echo "Linking react..."
    if [ "$MODE" = "regular" ] && [ -d "$NODE_MODULES_DIR/react" ]; then
        echo "  - Using target's existing react"
    else
        if [ -d "$OPENTUI_ROOT/node_modules/react" ]; then
            link_package "react@*" "react" "$OPENTUI_ROOT/node_modules/react"
        elif [ -d "$OPENTUI_ROOT/packages/react/node_modules/react" ]; then
            link_package "react@*" "react" "$OPENTUI_ROOT/packages/react/node_modules/react"
        else
            echo "⚠ Warning: react not found in OpenTUI node_modules"
        fi
    fi

    echo "Linking react-dom..."
    if [ "$MODE" = "regular" ] && [ -d "$NODE_MODULES_DIR/react-dom" ]; then
        echo "  - Using target's existing react-dom"
    else
        if [ -d "$OPENTUI_ROOT/node_modules/react-dom" ]; then
            link_package "react-dom@*" "react-dom" "$OPENTUI_ROOT/node_modules/react-dom"
        elif [ -d "$OPENTUI_ROOT/packages/react/node_modules/react-dom" ]; then
            link_package "react-dom@*" "react-dom" "$OPENTUI_ROOT/packages/react/node_modules/react-dom"
        else
            echo "⚠ Warning: react-dom not found in OpenTUI node_modules"
        fi
    fi

    echo "Linking react-reconciler..."
    if [ "$MODE" = "regular" ] && [ -d "$NODE_MODULES_DIR/react-reconciler" ]; then
        echo "  - Using target's existing react-reconciler"
    else
        if [ -d "$OPENTUI_ROOT/node_modules/react-reconciler" ]; then
            link_package "react-reconciler@*" "react-reconciler" "$OPENTUI_ROOT/node_modules/react-reconciler"
        elif [ -d "$OPENTUI_ROOT/packages/react/node_modules/react-reconciler" ]; then
            link_package "react-reconciler@*" "react-reconciler" "$OPENTUI_ROOT/packages/react/node_modules/react-reconciler"
        else
            echo "⚠ Warning: react-reconciler not found in OpenTUI node_modules"
        fi
    fi
fi

echo
echo "✓ OpenTUI development linking complete!"
if [ "$MODE" = "workspace" ]; then
    echo "  All workspace packages will now resolve to your dev version through Bun's cache."
else
    echo "  All packages will now resolve to your dev version."
fi
