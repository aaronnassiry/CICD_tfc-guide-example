# Sentinel Policies

This directory contains Sentinel policies for enforcing security rules in Terraform Cloud/HashiCorp Cloud Platform.

## Policies

### deny-blocked-ip-ports

**Enforcement Level:** `hard-mandatory`

**Purpose:** Prevents ingress rules that allow connectivity from IP `66.203.115.10/32` on ports 22 (SSH) and 3389 (RDP).

**What it checks:**
- Blocks security group rules (both `aws_security_group_rule` and inline `ingress` blocks in `aws_security_group`)
- Checks if the source IP is `66.203.115.10/32`
- Checks if the ports are 22 (SSH) or 3389 (RDP)
- Fails the policy check if both conditions are met

**Example violations:**
```hcl
# This will be blocked:
resource "aws_security_group_rule" "example" {
  type              = "ingress"
  from_port         = 22
  to_port           = 22
  protocol          = "tcp"
  cidr_blocks       = ["66.203.115.10/32"]  # ❌ Blocked IP
  security_group_id = aws_security_group.example.id
}
```

**Note:** The policy also blocks rules with `0.0.0.0/0` that include the blocked ports, as this would allow the blocked IP.

## Setup in HashiCorp Cloud Platform

1. Navigate to your organization → Settings → Policies
2. Click "Connect a new policy set"
3. Choose your workflow (VCS connection recommended)
4. Set **Policy set scope** to "Policies enforced globally" or specific projects/workspaces
5. Set **Policy framework** to "Sentinel"
6. Set **Policies path** to `policies/`
7. Connect the policy set

## Testing

You can test policies locally using the Sentinel CLI or in a development workspace before enforcing globally.
