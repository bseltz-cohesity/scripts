# CCS (Cohesity Cloud Services) — Microsoft 365

[← Back to CCS (Cohesity Cloud Services)](README.md)

Total scripts: **22**

## Protection & Recovery (22)

| Script | Language | Date Last Updated | Use Case |
| --- | --- | --- | --- |
| [autoprotectCcsM365MailboxesCSV.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/autoprotectCcsM365MailboxesCSV) | PowerShell | 2026-11-20 | This PowerShell script turns on auto-protection for all Ccs M365 mailboxes under a registered source, while excluding any mailboxes listed in a CSV file from that auto-protection. |
| [autoprotectCcsM365Sites.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/autoprotectCcsM365Sites) | PowerShell | 2026-10-02 | This PowerShell script turns on auto-protection for all Ccs M365 Sharepoint sites under a registered source, while excluding any sites already protected in other regions. |
| [autoprotectCcsM365SitesCSV.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/autoprotectCcsM365SitesCSV) | PowerShell | 2026-11-20 | This PowerShell script turns on auto-protection for all Ccs M365 Sharepoint sites under a registered source, while excluding any sites listed in a CSV file from that auto-protection. |
| [ccsM365MailboxExcludedFolders.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/ccsM365MailboxExcludedFolders) | PowerShell | 2026-01-13 | This powershell script lists the excluded folders for protected M365 mailboxes.. |
| [downloadCCSM365Files.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/downloadCCSM365Files) | PowerShell | 2026-07-18 | This PowerShell script searches for a protected M365 OneDrive or SharePoint object in Cohesity Cloud Services (Ccs), locates one or more files/folders within a backup snapshot, and downloads them as a zip file. |
| [downloadCcsM365MailboxItems.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/downloadCcsM365MailboxItems) | PowerShell | 2024-11-04 | This powershell script searches for mailbox items in a Ccs M365 Mailbox and downloads them as a PST file. |
| [downloadCcsM365MailboxPST.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/downloadCcsM365MailboxPST) | PowerShell | 2025-09-15 | This powershell script downloads M365 mailbox backups in CCS and downloads them as a PST file. |
| [protectCcsM365GroupsCSV.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/protectCcsM365GroupsCSV) | PowerShell | 2026-03-11 | This powershell script protects Ccs M365 Groups from a CSV. |
| [protectCcsM365Mailboxes.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/protectCcsM365Mailboxes) | PowerShell | 2025-04-04 | This powershell script protects Ccs M365 Mailboxes. |
| [protectCcsM365MailboxesCSV.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/protectCcsM365MailboxesCSV) | PowerShell | 2026-03-27 | This powershell script protects Ccs M365 Mailboxes from a CSV. |
| [protectCcsM365OneDriveCSV.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/protectCcsM365OneDriveCSV) | PowerShell | 2026-03-31 | This powershell script protects Ccs M365 OneDrives from a CSV. |
| [protectCcsM365SitesCSV.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/protectCcsM365SitesCSV) | PowerShell | 2026-10-29 | This powershell script protects Ccs M365 Sharepoint sites from a CSV. |
| [protectCcsM365TeamsCSV.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/protectCcsM365TeamsCSV) | PowerShell | 2026-03-11 | This powershell script protects Ccs M365 Teams from a CSV. |
| [restoreCcsM365Calendar.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/restoreCcsM365Calendar) | PowerShell | 2025-03-18 | This powershell script restores Ccs M365 Calendars. |
| [restoreCcsM365Mailbox.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/restoreCcsM365Mailbox) | PowerShell | 2026-08-18 | This powershell script restores Ccs M365 Mailboxes. |
| [restoreCcsM365OneDrive.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/restoreCcsM365OneDrive) | PowerShell | 2025-11-13 | This powershell script restores Ccs M365 OneDrives. |
| [restoreCcsM365Site.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/restoreCcsM365Site) | PowerShell | 2026-11-16 | This powershell script restores Ccs M365 Sites. |
| [restoreCcsM365Team.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/restoreCcsM365Team) | PowerShell | 2026-09-16 | This powershell script restores Ccs M365 Teams. |
| [unprotectCcsM365GroupsCSV.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/unprotectCcsM365GroupsCSV) | PowerShell | 2026-03-12 | This powershell script unprotects Ccs M365 Groups from a CSV. |
| [unprotectCcsM365MailboxesCSV.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/unprotectCcsM365MailboxesCSV) | PowerShell | 2026-03-03 | This powershell script unprotects Ccs M365 Mailboxes from a CSV. |
| [unprotectCcsM365OneDriveCSV.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/unprotectCcsM365OneDriveCSV) | PowerShell | 2026-03-09 | This powershell script unprotects Ccs M365 OneDrives from a CSV. |
| [unprotectCcsM365SitesCSV.ps1](https://github.com/cohesity/community-automation-samples/tree/main/ccs/powershell/unprotectCcsM365SitesCSV) | PowerShell | 2026-10-29 | This powershell script unprotects Ccs M365 Sharepoint sites from a CSV. |
