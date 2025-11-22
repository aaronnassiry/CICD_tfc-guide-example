# Copyright (c) HashiCorp, Inc.
# SPDX-License-Identifier: MPL-2.0

policy "allowed-terraform-version" {
  enforcement_level = "hard-mandatory"
}

policy "deny-blocked-instance-types" {
  enforcement_level = "hard-mandatory"
}
