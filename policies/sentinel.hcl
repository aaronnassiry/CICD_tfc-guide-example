# Copyright (c) HashiCorp, Inc.
# SPDX-License-Identifier: MPL-2.0

policy "allowed-terraform-version" {
  enforcement_level = "advisory"
}

policy "deny-blocked-instance-types" {
  enforcement_level = "advisory"
}
