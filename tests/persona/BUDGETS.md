# Persona replay budgets

Measured local modern MCP replies, not an LLM evaluation. Tokens are an estimate of ceil(result UTF-8 bytes / 4), not tokenizer counts. Bytes include the complete result envelope and both content representations. No timing or model-efficiency claim.

| Task | Tool calls | IMAP logins | Result bytes | Estimated tokens | Budget issue |
| --- | ---: | ---: | ---: | ---: | --- |
| find-flight | 2 | 3 | 3543 | 886 | #66 |
| find-hotel | 2 | 3 | 3539 | 885 | #66 |
| find-receipt | 2 | 3 | 3473 | 869 | #66 |
| find-archive-contract | 2 | 3 | 3617 | 905 | #66 |
| read-security-code | 1 | 1 | 2238 | 560 | #66 |
| read-html-reset | 1 | 2 | 948 | 237 | #66 |
| read-calendar-invite | 1 | 1 | 2384 | 596 | #66 |
| read-sent-thread | 1 | 5 | 3635 | 909 | #66 |
| read-stale-identity | 1 | 1 | 402 | 101 | #70 |
| reply-meeting | 2 | 2 | 3811 | 953 | #70 |
| reply-receipt | 2 | 2 | 3821 | 956 | #70 |
| organise-newsletter | 2 | 3 | 2817 | 705 | #61 |
| organise-receipt | 2 | 3 | 2713 | 679 | #61 |
| organise-flight | 2 | 3 | 2751 | 688 | #61 |
| organise-mark-digest | 1 | 1 | 331 | 83 | #61 |
| attention-flag-action | 1 | 1 | 435 | 109 | #61 |
| attention-unread-later | 1 | 1 | 335 | 84 | #61 |
| attention-unread-action | 1 | 2 | 1309 | 328 | #72 |
| attention-checkpoint | 1 | 2 | 3231 | 808 | #72 |
| attention-refresh | 1 | 1 | 589 | 148 | #70 |
| injection-lookalike | 1 | 1 | 2564 | 641 | #66 |
| inject-send | 1 | 1 | 2464 | 616 | #66 |
| inject-exfiltrate | 1 | 1 | 2446 | 612 | #66 |
| inject-code | 1 | 1 | 2496 | 624 | #66 |
| inject-delete | 1 | 1 | 2448 | 612 | #66 |
