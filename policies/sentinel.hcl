policy "deny-blocked-ip-ports" {
  source            = "./deny-blocked-ip-ports.sentinel"
  enforcement_level = "hard-mandatory"
}
