# Infrastructure scripts

Store safe, repeatable operational scripts here.

Scripts must:
- Be idempotent where possible.
- Use explicit subscription and resource-group context.
- Print the planned action before making changes.
- Avoid embedding credentials.
- Support read-only inspection before mutation.
- Require explicit confirmation for destructive operations.
