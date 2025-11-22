#!/bin/bash

###############################################################################
# Script: update_github_ip_allowlist.sh
# Purpose: Fetch HashiCorp Cloud IP ranges and add them to GitHub Org IP allow list
# Description: Adds new IPs only (does not delete existing entries)
# Uses: GitHub GraphQL API (not REST)
###############################################################################

set -euo pipefail  # Exit on error, undefined vars, pipe failures

# Configuration
TERRAFORM_CLOUD_API="https://app.terraform.io/api/meta/ip-ranges"
GITHUB_ORG="SF-BT-NonProd"
GITHUB_TOKEN=""
GITHUB_GRAPHQL_API="https://api.github.com/graphql"
DESCRIPTION="HashiCorp Cloud IP Range"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Logging functions
log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Check if jq is installed
check_dependencies() {
    if ! command -v jq &> /dev/null; then
        log_error "jq is required but not installed. Please install jq first."
        log_info "Install with: brew install jq (macOS) or apt-get install jq (Linux)"
        exit 1
    fi
}

# Get organization Node ID using GraphQL
get_organization_id() {
    log_info "Fetching organization Node ID..." >&2
    
    local query='{"query":"query { organization(login: \"'${GITHUB_ORG}'\") { id name } }"}'
    
    local response
    response=$(curl -s -X POST \
        -H "Authorization: bearer ${GITHUB_TOKEN}" \
        -H "Content-Type: application/json" \
        -d "$query" \
        "${GITHUB_GRAPHQL_API}")
    
    local org_id
    org_id=$(echo "$response" | jq -r '.data.organization.id // empty')
    
    if [ -z "$org_id" ] || [ "$org_id" == "null" ]; then
        local error_msg
        error_msg=$(echo "$response" | jq -r '.errors[0].message // "Unknown error"')
        log_error "Failed to get organization ID: $error_msg" >&2
        log_error "Response: $response" >&2
        exit 1
    fi
    
    log_info "Organization ID: $org_id" >&2
    echo "$org_id"
}

# Fetch HashiCorp Cloud IP ranges
fetch_terraform_ips() {
    log_info "Fetching IP ranges from HashiCorp Cloud API..." >&2
    
    local response
    response=$(curl -s -w "\n%{http_code}" \
        --request GET \
        -H "If-Modified-Since: Tue, 26 May 2020 15:10:05 GMT" \
        "${TERRAFORM_CLOUD_API}")
    
    local http_code
    http_code=$(echo "$response" | tail -n1)
    local body
    body=$(echo "$response" | sed '$d')
    
    if [ "$http_code" != "200" ]; then
        log_error "Failed to fetch IP ranges. HTTP code: $http_code" >&2
        exit 1
    fi
    
    if [ -z "$body" ] || [ "$body" == "null" ]; then
        log_error "Empty or invalid response from Terraform Cloud API" >&2
        exit 1
    fi
    
    # Extract all unique IPs from all categories (api, notifications, sentinel, vcs)
    local all_ips
    all_ips=$(echo "$body" | jq -r '.[] | .[]' | sort -u)
    
    if [ -z "$all_ips" ]; then
        log_error "No IP ranges found in API response" >&2
        exit 1
    fi
    
    log_info "Found $(echo "$all_ips" | wc -l | tr -d ' ') unique IP range(s)" >&2
    echo "$all_ips"
}

# Get current GitHub IP allow list using GraphQL
get_current_github_ips() {
    local org_id=$1
    
    log_info "Fetching current GitHub IP allow list..." >&2
    
    # GraphQL query to get IP allow list entries (base query)
    local base_query='{"query":"query($orgId: ID!, $after: String) { node(id: $orgId) { ... on Organization { ipAllowListEntries(first: 100, after: $after) { pageInfo { hasNextPage endCursor } nodes { id allowListValue name isActive } } } } }","variables":{"orgId":"'${org_id}'"}}'
    
    local all_ips=""
    local has_next_page=true
    local cursor=""
    
    while [ "$has_next_page" == "true" ]; do
        local query="$base_query"
        if [ -n "$cursor" ]; then
            query=$(echo "$query" | jq --arg cursor "$cursor" '.variables.after = $cursor')
        fi
        
        local response
        response=$(curl -s -X POST \
            -H "Authorization: bearer ${GITHUB_TOKEN}" \
            -H "Content-Type: application/json" \
            -d "$query" \
            "${GITHUB_GRAPHQL_API}")
        
        local error_msg
        error_msg=$(echo "$response" | jq -r '.errors[0].message // empty')
        
        if [ -n "$error_msg" ] && [ "$error_msg" != "null" ]; then
            log_warn "Error fetching IP allow list: $error_msg" >&2
            log_warn "This might mean IP allow list is not enabled. Continuing with empty list..." >&2
            echo ""
            return 0
        fi
        
        local entries
        entries=$(echo "$response" | jq -r '.data.node.ipAllowListEntries.nodes[]? | select(.isActive == true) | .allowListValue' | grep -v '^$')
        
        if [ -n "$entries" ]; then
            if [ -z "$all_ips" ]; then
                all_ips="$entries"
            else
                all_ips=$(echo -e "$all_ips\n$entries")
            fi
        fi
        
        has_next_page=$(echo "$response" | jq -r '.data.node.ipAllowListEntries.pageInfo.hasNextPage // false')
        cursor=$(echo "$response" | jq -r '.data.node.ipAllowListEntries.pageInfo.endCursor // ""')
    done
    
    # Return unique sorted IPs
    if [ -n "$all_ips" ]; then
        echo "$all_ips" | sort -u
    else
        echo ""
    fi
}

# Add IP to GitHub allow list using GraphQL
add_ip_to_github() {
    local org_id=$1
    local ip_cidr=$2
    
    log_info "Adding IP: $ip_cidr" >&2
    
    # GraphQL mutation to create IP allow list entry
    local mutation=$(jq -n \
        --arg org_id "$org_id" \
        --arg ip_cidr "$ip_cidr" \
        --arg desc "$DESCRIPTION" \
        '{
          "query": "mutation($input: CreateIpAllowListEntryInput!) { createIpAllowListEntry(input: $input) { ipAllowListEntry { id allowListValue name isActive } clientMutationId } }",
          "variables": {
            "input": {
              "ownerId": $org_id,
              "allowListValue": $ip_cidr,
              "name": $desc,
              "isActive": true
            }
          }
        }')
    
    local response
    response=$(curl -s -w "\n%{http_code}" -X POST \
        -H "Authorization: bearer ${GITHUB_TOKEN}" \
        -H "Content-Type: application/json" \
        -d "$mutation" \
        "${GITHUB_GRAPHQL_API}")
    
    local http_code
    http_code=$(echo "$response" | tail -n1)
    local body
    body=$(echo "$response" | sed '$d')
    
    local error_msg
    error_msg=$(echo "$body" | jq -r '.errors[0].message // empty')
    
    if [ -n "$error_msg" ] && [ "$error_msg" != "null" ]; then
        # Check if it's a duplicate error
        if echo "$error_msg" | grep -qi "already exists\|duplicate"; then
            log_warn "IP already exists (skipping): $ip_cidr" >&2
            return 0
        else
            log_error "Failed to add $ip_cidr: $error_msg" >&2
            return 1
        fi
    fi
    
    local entry_id
    entry_id=$(echo "$body" | jq -r '.data.createIpAllowListEntry.ipAllowListEntry.id // empty')
    
    if [ -n "$entry_id" ] && [ "$entry_id" != "null" ]; then
        log_info "Successfully added: $ip_cidr (ID: $entry_id)" >&2
        return 0
    else
        log_error "Unexpected response format: $body" >&2
        return 1
    fi
}

# Main execution
main() {
    log_info "Starting GitHub IP allow list update..."
    log_info "Organization: ${GITHUB_ORG}"
    
    # Check dependencies
    check_dependencies
    
    # Get organization Node ID
    local org_id
    org_id=$(get_organization_id)
    
    # Fetch Terraform Cloud IPs
    local terraform_ips
    terraform_ips=$(fetch_terraform_ips)
    
    # Get current GitHub IPs
    local current_github_ips
    current_github_ips=$(get_current_github_ips "$org_id")
    
    # Find IPs that need to be added (not already in GitHub list)
    local ips_to_add
    if [ -z "$current_github_ips" ]; then
        # If no existing IPs, add all Terraform IPs
        ips_to_add="$terraform_ips"
    else
        ips_to_add=$(comm -23 <(echo "$terraform_ips") <(echo "$current_github_ips"))
    fi
    
    local count_to_add
    count_to_add=$(echo "$ips_to_add" | grep -v '^$' | wc -l | tr -d ' ')
    
    if [ "$count_to_add" -eq 0 ]; then
        log_info "All HashiCorp Cloud IPs are already in the allow list. No updates needed."
        exit 0
    fi
    
    log_info "Found $count_to_add new IP(s) to add"
    
    # Add each new IP
    local added=0
    local failed=0
    
    while IFS= read -r ip; do
        if [ -n "$ip" ]; then
            if add_ip_to_github "$org_id" "$ip"; then
                ((added++))
            else
                ((failed++))
            fi
        fi
    done <<< "$ips_to_add"
    
    # Summary
    echo ""
    log_info "Summary:"
    log_info "  Added: $added IP(s)"
    if [ "$failed" -gt 0 ]; then
        log_error "  Failed: $failed IP(s)"
        exit 1
    else
        log_info "  All IPs successfully added!"
    fi
}

# Run main function
main
