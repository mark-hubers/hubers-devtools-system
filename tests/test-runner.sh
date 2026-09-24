#!/bin/zsh
# ============================================================================
# Test Runner - Main orchestrator for hubers-devtools tests
# ============================================================================
# Usage:
#   ./test-runner.sh           # Run all tests
#   ./test-runner.sh path      # Run specific test
#   ./test-runner.sh tools     # Run specific test
# ============================================================================

# Get script directory
SCRIPT_DIR="${0:a:h}"
DEVTOOLS_DIR="${SCRIPT_DIR:h}"

# Source test utilities
source "$DEVTOOLS_DIR/lib/test-utils.sh"

# ============================================================================
# Load Test Modules
# ============================================================================

load_test_modules() {
    for test_file in "$SCRIPT_DIR/tests.d"/*.sh; do
        [[ -f "$test_file" ]] && source "$test_file"
    done
}

# ============================================================================
# Run All Tests
# ============================================================================

run_all_tests() {
    print_test_header

    # Load all test modules
    load_test_modules

    # Run each test function in order
    test_path
    test_aliases
    test_core_tools
    test_favorites
    test_plugins
    test_config
    test_asdf
    test_functions
    test_github_toolkit
    test_github_identity
    test_github_properties_rulesets
    test_bookmarks
    test_aws_identity
    test_awsid_mint
    test_zshenv
    test_github_toolkit_integration

    # Print summary and exit with appropriate code
    print_test_summary
}

# ============================================================================
# Run Single Test
# ============================================================================

run_single_test() {
    local test_name="$1"

    print_test_header

    # Load all test modules (needed for helpers)
    load_test_modules

    case "$test_name" in
        path)
            test_path
            ;;
        aliases)
            test_aliases
            ;;
        tools|core-tools)
            test_core_tools
            ;;
        favorites|fav)
            test_favorites
            ;;
        plugins|extensions)
            test_plugins
            ;;
        config|preservation)
            test_config
            ;;
        asdf|versions)
            test_asdf
            ;;
        functions|funcs)
            test_functions
            ;;
        github|gh|github-toolkit)
            test_github_toolkit
            ;;
        identity|ghid|github-identity)
            test_github_identity
            ;;
        properties|rulesets|ghprop|ghruleset)
            test_github_properties_rulesets
            ;;
        bookmarks|bm)
            test_bookmarks
            ;;
        aws-identity|awsid)
            test_aws_identity
            ;;
        mint|awsid-mint)
            test_awsid_mint
            ;;
        zshenv|env)
            test_zshenv
            ;;
        github-live|gh-live|github-integration)
            test_github_toolkit_integration
            ;;
        *)
            echo "Unknown test: $test_name"
            echo ""
            echo "Available tests:"
            echo "  path        - PATH configuration"
            echo "  aliases     - Aliases and functions"
            echo "  tools       - Core tool availability"
            echo "  favorites   - Favorites system"
            echo "  plugins     - Plugin detection"
            echo "  config      - Configuration preservation"
            echo "  asdf        - asdf version manager"
            echo "  functions   - Modular functions (.d directories)"
            echo "  properties  - ghprop / ghruleset / ghaudit fronting (offline)"
            echo "  bookmarks   - bm save/jump/tag/scope/remote/migration (offline, temp file)"
            echo "  github      - GitHub CLI toolkit"
            echo "  github-live - GitHub toolkit live integration checks (opt-in)"
            echo ""
            exit 1
            ;;
    esac

    print_test_summary
}

# ============================================================================
# Main
# ============================================================================

if [[ -n "$1" ]]; then
    run_single_test "$1"
else
    run_all_tests
fi
