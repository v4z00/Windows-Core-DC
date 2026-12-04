[English](README.md) | [Deutsch](README.de.md)

# Windows Core DC

[![CI (staging)](https://github.com/v4z00/Windows-Core-DC/actions/workflows/ci.yml/badge.svg?branch=staging)](https://github.com/v4z00/Windows-Core-DC/actions/workflows/ci.yml?query=branch%3Astaging)

Eigenständige lokale Administrationskonsole für Windows Server Core und zusätzlich
ein unabhängig aktualisierbares Allgm-Add-on. AD-Menüs, Dienste und Health-Abfragen
nutzen externe JSON-Konfiguration. Eine Funktion pro Datei; gemeinsame SQL-, Mail-,
Telegram- und Signierlogik kommt bei Integration aus Allgm.

Der freigegebene Controllercode liegt auf `main`. Signierte Bereitstellung
und ausgewählte Aufgaben vor dem breiteren Einsatz auf einem
Domänencontroller im Pilot prüfen.
[Änderungen](CHANGELOG.md) · [Bedienung und Installation](README.md) ·
[Ansible-Deployment und Rückweg](integration/core-dc.md).

**WIP-Pilotaufgabe** · [DFSR-Ereignisse und Meldung bis Checkmk abnehmen](integration/core-dc.md#dfsr-pilot).

Der native Installer verwaltet HKCU-Autostart für den aktuellen Benutzer. Das
Ansible-Deployment richtet den schaltbaren Autostart für jede interaktive Anmeldung
in der Administratorgruppe ein. Für regelmäßige Healthchecks kann eine eigene
Hintergrundaufgabe aktiviert werden. SQLite speist die Job-Zusammenfassung und
Checkmk. Bestehende fremde Aufgaben und Altstarter bleiben erhalten.
Code, private Konfiguration und Laufzeitdaten sind getrennt. Keine produktiven
Zugangsdaten, Domains, Zertifikate oder Hostprogramme gehören in dieses Repo.

CoreDC wird mit eigener HTTPS-Quelle und SHA-Liste als `# addon=CoreDC` in der lokalen
`versions.txt` registriert. Danach prüft der normale Update-Checker das Modul mit,
inklusive Konflikterkennung und Sicherung/Rollback des Controllercodes. Das ist
keine automatische Rücknahme bereits auf Windows verteilten Codes; dafür den
gewählten alten Stand erneut verteilen und die private Konfigurationssicherung
prüfen. Private Hosting-Skripte bleiben im lokalen Skriptprojekt.
