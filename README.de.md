[English](README.md) | [Deutsch](README.de.md)

# Windows Core DC

Interaktive Verwaltungskonsole für Windows Server Core und Domänencontroller mit
AD-Verwaltung, Dienstzuständen und Systemdiagnose. Umgebungswerte stehen in einer
externen Konfiguration.

Die Suite wird gerade aus dem privaten Bestand vorbereitet. Das erste Grundgerüst
ist ein Entwicklungsstand, kein installierter oder betrieblich freigegebener Release.
Entwicklung auf `staging`; ein Quellcommit ist kein produktiver Rollout.

Beim Deployment gehört ein schaltbarer Autostart bei administrativer Anmeldung dazu.
Interaktive Menüs laufen in der Sitzung des angemeldeten Administrators. Hintergrund-
jobs bleiben getrennt. Signierung, SQLite und Benachrichtigungen verwenden die
Ansible-Allgm-Library; keine zweite allgemeine Library wird kopiert.

Echte Konfigurationen, Zugangsdaten und Signierschlüssel/Zertifikate bleiben privat.
Der Originalbestand bleibt im privaten Archiv. GPO-Verknüpfungen erfolgen manuell;
dieses Repository verteilt keine Richtlinien auf OUs.
