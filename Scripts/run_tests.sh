#!/bin/bash

# Luma Test Runner Script
# Usage: ./Scripts/run_tests.sh [unit|integration|ui|all]

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_PATH="$(dirname "$SCRIPT_DIR")/Luma.xcodeproj"
SCHEME="Luma"
DESTINATION="platform=iOS Simulator,name=iPhone 16,OS=18.6"
RESULT_BUNDLE_PATH="./TestResults"

# Create results directory
mkdir -p "$RESULT_BUNDLE_PATH"

print_header() {
    echo ""
    echo "============================================"
    echo -e "${YELLOW}$1${NC}"
    echo "============================================"
    echo ""
}

print_success() {
    echo -e "${GREEN}$1${NC}"
}

print_error() {
    echo -e "${RED}$1${NC}"
}

print_info() {
    echo -e "${BLUE}$1${NC}"
}

check_xcodebuild() {
    if ! command -v xcodebuild &> /dev/null; then
        print_error "xcodebuild not found. Please install Xcode."
        exit 1
    fi
}

check_xcpretty() {
    if command -v xcpretty &> /dev/null; then
        USE_XCPRETTY=true
    else
        USE_XCPRETTY=false
        print_info "xcpretty not found. Install with: gem install xcpretty"
        print_info "Continuing without xcpretty formatting..."
    fi
}

run_xcodebuild() {
    local cmd="$1"
    if [ "$USE_XCPRETTY" = true ]; then
        eval "$cmd" | xcpretty --color
        return ${PIPESTATUS[0]}
    else
        eval "$cmd"
    fi
}

build_for_testing() {
    print_header "Building for Testing"

    local cmd="xcodebuild build-for-testing \
        -project \"$PROJECT_PATH\" \
        -scheme \"$SCHEME\" \
        -destination \"$DESTINATION\" \
        -quiet"

    if run_xcodebuild "$cmd"; then
        print_success "Build Succeeded!"
    else
        print_error "Build Failed!"
        exit 1
    fi
}

run_unit_tests() {
    print_header "Running Unit Tests"

    # Remove old result bundle
    rm -rf "$RESULT_BUNDLE_PATH/UnitTests.xcresult"

    local cmd="xcodebuild test \
        -project \"$PROJECT_PATH\" \
        -scheme \"$SCHEME\" \
        -destination \"$DESTINATION\" \
        -only-testing:LumaTests/Unit \
        -resultBundlePath \"$RESULT_BUNDLE_PATH/UnitTests.xcresult\" \
        -enableCodeCoverage YES"

    if run_xcodebuild "$cmd"; then
        print_success "Unit Tests Passed!"
    else
        print_error "Unit Tests Failed!"
        exit 1
    fi
}

run_integration_tests() {
    print_header "Running Integration Tests"

    # Remove old result bundle
    rm -rf "$RESULT_BUNDLE_PATH/IntegrationTests.xcresult"

    local cmd="xcodebuild test \
        -project \"$PROJECT_PATH\" \
        -scheme \"$SCHEME\" \
        -destination \"$DESTINATION\" \
        -only-testing:LumaTests/Integration \
        -resultBundlePath \"$RESULT_BUNDLE_PATH/IntegrationTests.xcresult\" \
        -enableCodeCoverage YES"

    if run_xcodebuild "$cmd"; then
        print_success "Integration Tests Passed!"
    else
        print_error "Integration Tests Failed!"
        exit 1
    fi
}

run_ui_tests() {
    print_header "Running UI Tests"

    # Remove old result bundle
    rm -rf "$RESULT_BUNDLE_PATH/UITests.xcresult"

    local cmd="xcodebuild test \
        -project \"$PROJECT_PATH\" \
        -scheme \"$SCHEME\" \
        -destination \"$DESTINATION\" \
        -only-testing:LumaUITests \
        -resultBundlePath \"$RESULT_BUNDLE_PATH/UITests.xcresult\""

    if run_xcodebuild "$cmd"; then
        print_success "UI Tests Passed!"
    else
        print_error "UI Tests Failed!"
        exit 1
    fi
}

run_all_tests() {
    print_header "Running All Tests"

    # Remove old result bundle
    rm -rf "$RESULT_BUNDLE_PATH/AllTests.xcresult"

    local cmd="xcodebuild test \
        -project \"$PROJECT_PATH\" \
        -scheme \"$SCHEME\" \
        -destination \"$DESTINATION\" \
        -resultBundlePath \"$RESULT_BUNDLE_PATH/AllTests.xcresult\" \
        -enableCodeCoverage YES"

    if run_xcodebuild "$cmd"; then
        print_success "All Tests Passed!"
    else
        print_error "Some Tests Failed!"
        exit 1
    fi
}

generate_coverage_report() {
    print_header "Generating Coverage Report"

    # Find the most recent xcresult bundle
    LATEST_RESULT=$(ls -t "$RESULT_BUNDLE_PATH"/*.xcresult 2>/dev/null | head -1)

    if [ -z "$LATEST_RESULT" ]; then
        print_info "No test results found"
        return
    fi

    xcrun xccov view --report --json "$LATEST_RESULT" > "$RESULT_BUNDLE_PATH/coverage.json" 2>/dev/null || true
    print_success "Coverage report generated: $RESULT_BUNDLE_PATH/coverage.json"
}

list_simulators() {
    print_header "Available Simulators"
    xcrun simctl list devices available | grep -E "iPhone|iPad"
}

clean() {
    print_header "Cleaning Build"

    xcodebuild clean \
        -project "$PROJECT_PATH" \
        -scheme "$SCHEME" \
        -quiet

    rm -rf "$RESULT_BUNDLE_PATH"

    print_success "Clean completed!"
}

show_help() {
    echo "Luma Test Runner"
    echo ""
    echo "Usage: $0 [command]"
    echo ""
    echo "Commands:"
    echo "  unit          Run unit tests only"
    echo "  integration   Run integration tests only"
    echo "  ui            Run UI tests only"
    echo "  all           Run all tests (default)"
    echo "  build         Build for testing without running tests"
    echo "  coverage      Generate coverage report from last test run"
    echo "  simulators    List available iOS simulators"
    echo "  clean         Clean build artifacts"
    echo "  help          Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0 unit       # Run only unit tests"
    echo "  $0 all        # Run all tests"
    echo "  $0            # Run all tests (default)"
    echo ""
    echo "Results are saved to: $RESULT_BUNDLE_PATH"
}

# Main
check_xcodebuild
check_xcpretty

case "${1:-all}" in
    unit)
        build_for_testing
        run_unit_tests
        generate_coverage_report
        ;;
    integration)
        build_for_testing
        run_integration_tests
        generate_coverage_report
        ;;
    ui)
        build_for_testing
        run_ui_tests
        ;;
    all)
        build_for_testing
        run_all_tests
        generate_coverage_report
        ;;
    build)
        build_for_testing
        ;;
    coverage)
        generate_coverage_report
        ;;
    simulators)
        list_simulators
        ;;
    clean)
        clean
        ;;
    help|--help|-h)
        show_help
        ;;
    *)
        print_error "Unknown command: $1"
        show_help
        exit 1
        ;;
esac

echo ""
print_success "Done!"
