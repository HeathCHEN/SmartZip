# Security Policy / 安全策略

## Supported versions / 支持版本

Only the latest release is supported with security fixes.

| Version | Supported |
| --- | --- |
| 4.10.x (latest) | :white_check_mark: |
| older releases | :x: |

## Reporting a vulnerability / 报告安全问题

Please **do not** open a public issue for security problems.

- Preferred: use GitHub's **private vulnerability reporting**
  (Security tab → Advisories → *Report a vulnerability*).
- You can also use GitHub **Security Advisories** to start a private discussion.

请**不要**为安全问题开公开 issue，优先使用仓库 Security 页面的
“Report a vulnerability”（私密漏洞报告）。

Please include:

- SmartZip version (see About page / exe properties)
- Windows version
- A description of the issue and, if possible, a minimal archive or reproduction steps

## Scope / 范围

In scope:

- SmartZip.exe / Contextmenu.exe behavior (archive handling, path handling, command execution)
- Update mechanism and packaged scripts (`Update.ps1`, `build.ps1`)

Out of scope:

- Vulnerabilities in bundled third-party binaries (7-Zip, tar/bsdtar, WinRAR if the user installed it)
- Issues caused by intentionally malformed local archives that only affect the reporter's own machine

## Disclosure / 披露

We will try to acknowledge reports within a few days and agree on a disclosure
timeline with you before any public details are published.
