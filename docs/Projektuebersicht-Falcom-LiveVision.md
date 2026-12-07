# Projektuebersicht: Falcom, Kran-SPS und LiveVision

Stand: 03.12.2026. Grundlage sind der lokal vorliegende Quellcode und die SQL-Skripte. Die tatsaechlich auf dem Kundenserver installierten Prozeduren, OPC-Konfigurationen und Programmversionen wurden fuer diese Uebersicht nicht live geprueft. Insbesondere koennen SQL-Skripte im Projekt von der produktiven Datenbank abweichen.

## Komponenten und Zusammenhaenge

- **Falcom** ist der Vermittler zwischen SQL-Datenbank und den angebundenen Steuerungen. Ein Hintergrunddienst beobachtet anstehende Kranfahrten, verwaltet deren Ablauf und kommuniziert mit der Kran-SPS ueber OPC UA. Falcom kann als Windows-Dienst oder lokal als Konsole laufen.
- **FalcomWpf** ist eine Windows-Oberflaeche. Sie nutzt Falcom-Core und dessen Konfiguration; sie ist nicht einfach nur ein Fenster fuer einen separat laufenden Falcom-Dienst. Ein gleichzeitiger Betrieb und die Konfiguration der jeweiligen Instanz muessen daher bewusst betrachtet werden.
- **SQL-Datenbank FG** enthaelt unter anderem Auftraege, Stammdaten, Kranpositionen, die aktuelle Fahrt, Produktionsdaten und die Event-/OPC-Node-Konfiguration. SQL-Prozeduren entscheiden wesentliche Teile des Fahrablaufs.
- **Kran-SPS** fuehrt die physische Kranfahrt aus und meldet Werte und Ereignisse ueber OPC UA. Falcom liefert Auftrags- und Stammdaten. Die Sicherheitsfunktionen der SPS sind hier nicht beschrieben oder verifiziert.
- **LiveVision Service** stellt Kanaele und Visualisierungskonfiguration fuer die Webanwendung bereit und kann selbst OPC-UA-Werte beziehen, etwa fuer die Kranvisualisierung. Die Live-Anzeige ist von der Falcom-Fahrtsteuerung zu unterscheiden.
- **Webseite FG LiveVision** dient unter anderem zur Bedienung, Stammdaten- und Auftragsverwaltung sowie Anzeige. Fachliche Daten werden teilweise direkt aus SQL gelesen oder geschrieben; Livewerte fuer die Visualisierung kommen ueber den LiveVision Service.

Vereinfachter Datenfluss: Webseite <-> SQL FG <-> Falcom <-> OPC UA <-> Kran-SPS. Fuer die Visualisierung kommen Livewerte ueber LiveVision Service zur Webseite. Die Verfuegbarkeit der Webseite ist nicht gleichbedeutend mit einer betriebsbereiten Kransteuerung.

## Automatik einer Kranfahrt

1. Ein Chargier- oder Einlagerauftrag liegt mit den erforderlichen fachlichen Daten in SQL vor. Bei Chargierauftraegen sind insbesondere Freigabe und berechnete Quellen relevant.
2. Der `DatabaseOrderPoller` prueft etwa alle zwei Sekunden ueber `FALCOM_IsOrderInProgress` und `FALCOM_HasPendingKranfahrt`, ob eine weitere Fahrt ansteht. Ein belegter Slot blockiert die Auswahl. Bei Fehlern der Aktivitaetspruefung blockiert der Poller vorsorglich.
3. Der Falcom-Worker ruft `FALCOM_TryCreateNextAktuelleFahrt` auf. Die SQL-Prozedur waehlt Auftrag, Quelle, Ziel und Unterpositionen und legt die Teilfahrt in `FALCOM_AKTUELLE_FAHRT` ab. Dort wird hoechstens eine aktuelle Fahrt verwaltet.
4. Der zentrale SPS-Sender verarbeitet den Sendestatus und uebertraegt die Fahrt per `Event_102` an die Kran-SPS. Die Payload wird geschrieben, bevor der Event-Zaehler als Trigger geschrieben wird.
5. Die SPS bearbeitet die Fahrt und meldet deren Ende mit `Event_202` und Istmasse. Bei Status 0 wird die Fahrt regulaer abgeschlossen und die Datenbankverarbeitung angestossen. Bei Status ungleich 0 bleibt die aktuelle Fahrt gesperrt; sie wird nicht automatisch wiederholt. Ein Bediener kann sie gezielt wiederholen oder abbrechen.
6. Nach Abschluss und Freigabe des aktuellen Slots kann der Poller die naechste Teilfahrt anstossen. Bei Einlagerungen signalisiert `Event_207` einen leeren LKW-Platz und kann den Einlagerauftrag regulaer beenden.

Die SQL-Prozeduren pruefen die Zuordnung eingehender Rueckmeldungen zur aktuellen Fahrt. Das Verhalten der tatsaechlichen SPS, etwa bei wiederholten Telegrammen, muss mit der SPS-Implementierung abgestimmt werden.

## Prioritaet der Fahrten

Die Prioritaet wird in den Datenbankprozeduren bestimmt, nicht durch die Webseite oder die Reihenfolge der OPC-Telegramme:

1. **Bereits aktuelle Fahrt:** Solange `FALCOM_AKTUELLE_FAHRT` belegt ist, wird keine neue Fahrt erzeugt. Eine laufende Fahrt wird durch einen neu eintreffenden Auftrag nicht automatisch unterbrochen.
2. **Chargieren vor Einlagern:** Ein geeigneter Chargierauftrag wird zuerst betrachtet. Das lokale SQL-Skript waehlt freigegebene oder in Arbeit befindliche, nicht gesperrte und nicht fertige Auftraege nach `EingabeDatumZeit`, dann ID. Fuer Quellen gilt `ChargierReihenfolge`, anschliessend `PositionsNr` und ID; nur aktive berechnete Quellen mit Restmenge kommen in Betracht.
3. **Einlagern:** Wenn im entsprechenden Auswahlpfad kein vorrangiger Chargierauftrag ausgewaehlt wird, wird ein offener Einlagerauftrag nach `Reihenfolge`, dann ID betrachtet. Einlager-Teilfahrten werden laut Skript bis zur LKW-leer-Meldung erzeugt; eine feste Sollmenge pro Fahrt ist dort nicht vorgesehen.

Ein vorhandener Chargierauftrag mit fehlenden oder ungueltigen Voraussetzungen fuehrt nicht automatisch dazu, dass stattdessen eingelagert wird. Die exakten Bedingungen und Reihenfolgen sind anhand der installierten Version von `FALCOM_HasPendingKranfahrt` und `FALCOM_TryCreateNextAktuelleFahrt` zu verifizieren. Es handelt sich nicht um eine Aussage zur Produktionsdatenbank ohne deren Pruefung.

## Telegramme zur Kran-SPS

Die Ereignisse und OPC-Nodes werden ueber `FALCOM_EVENTS` und `FALCOM_EVENT_OPC_NODES` konfiguriert. Ob ein bestimmtes Telegramm am Standort aktiv und korrekt zugeordnet ist, haengt von dieser Konfiguration ab.

| Event | Richtung | Bedeutung und wesentliche Inhalte |
| --- | --- | --- |
| 101 | Falcom -> Kran-SPS | Falcom-Lebenszaehler. |
| 201 | Kran-SPS -> Falcom | SPS-Lebenszaehler; Falcom ueberwacht den Datenfluss und versucht bei Ausbleiben einen Reconnect. |
| 102 | Falcom -> Kran-SPS | Fahrauftrag: `Nr`, `TeilNr`, `Quelle`, `Ziel`, `QuelleUnterPos`, `ZielUnterPos`, `SollMasse`, positive/negative Massentoleranz, `MaterialNr` und Event-Zaehler. |
| 202 | Kran-SPS -> Falcom | Ende einer Teilfahrt: Auftrags- und Teilfahrtnummer, Quelle, Ziel, Status, Istmasse und Aenderungszaehler. Status 0 steht fuer regulaeren Abschluss; anderer Status fuehrt zur Sperre. |
| 203 | Kran-SPS -> Falcom | Kranstatus und Positionen, unter anderem Kran/Katze/Hub sowie Magnet und Nettomasse. |
| 204 / 104 | SPS -> Falcom / Falcom -> SPS | Anforderung und Antwort mit Bunker-/Materialzuordnung. |
| 205 / 105 | SPS -> Falcom / Falcom -> SPS | Anforderung und Antwort zu Materialeigenschaften; zusaetzlich existiert ein datenbankgesteuerter Import-/Exportpfad. |
| 206 / 106 | SPS -> Falcom / Falcom -> SPS | Anforderung und Antwort mit Kranpositionsdaten einschliesslich berechneter X/Y-Anfahrpunkte. |
| 207 | Kran-SPS -> Falcom | LKW-Platz leer mit Auftragsnummer, Teilfahrt, LKW-Platz und Aenderungszaehler. |

Die Verarbeitung von Anforderungen 205 und 206 wird laut Worker waehrend einer aktiven Kranfahrt nicht beantwortet, um die Fahrtsteuerung nicht zu blockieren. Details zum weiteren Umgang mit diesen Anforderungen und zum Verhalten der SPS muessen am installierten Stand geprueft werden.

## Positionen und Unterpositionen

`FALCOM_KRAN_POSITION` enthaelt die konfigurierten Orte und deren Geometrie, darunter Startkoordinaten, Breite, Laenge und `AnzahlPositionen`. Das aktive `FALCOM_KRAN_LAYOUT` liefert unter anderem Magnetabmessungen und Randabstand.

Die SQL-Funktion `FALCOM_GetKranPositionAnfahrpunkte()` berechnet daraus fuer Lagerboxen und LKW-Plaetze ein Raster mit `PunktNr`, `KatzeX` und `KranY`. Die Rohdaten der Position allein enthalten nicht automatisch die einzelnen berechneten Koordinaten. Das lokale Event-106-Skript stellt maximal zehn Anfahrpunkte je Position als SPS-Array bereit. Die Punktnummern beginnen bei 1; der im SQL-Skript erzeugte Arrayindex beginnt bei 0. Die konkrete Auswertung dieser Nummerierung in der SPS ist vor Ort zu bestaetigen.

`FALCOM_GetNextKranPositionUnterposition` waehlt die naechste Punktnummer zyklisch und schreibt sie getrennt nach `PositionID` und Rolle `QUELLE`/`ZIEL` in `FALCOM_KRAN_POSITION_RINGSTATUS`. Der Ringstatus wird beim Erzeugen der Fahrt fortgeschrieben. Er ist daher die zuletzt ausgewaehlte und nicht zwingend die physisch zuletzt angefahrene Unterposition.

## Wiederanlauf und Fehler

- Der Worker liest beim Programmstart eine vorhandene aktuelle Fahrt aus der Datenbank. Fuer die Sendestatus `GESENDET` und `SENDET` sieht der Code eine erneute Sendung von Event 102 vor; die Behandlung auf SPS-Seite muss zum Wiederanlaufkonzept passen.
- Ein Rueckmeldefehler aus Event 202 wird unter `SPS_RUECKMELDEFEHLER` festgehalten. Der aktuelle Slot bleibt belegt, bis eine Bedienerentscheidung erfolgt.
- Ein Verbindungsverlust und ein fachlicher Fehlerstatus sind unterschiedliche Faelle; die OPC-Ueberwachung hat eigene Reconnect- und Sendeversuchswege.
- Die Datenbank enthaelt die Zuordnung der Event-Namen und OPC-Nodes. Eine fehlende Datenbankverbindung oder unvollstaendige Node-Konfiguration kann den Start bzw. die Kommunikation verhindern.

## Wichtige Stellen im Projekt

- `Falcom.Core/DatabaseOrderPoller.cs`: zyklische Suche nach anstehenden Fahrten.
- `Falcom.Core/Worker.cs`: Eventverarbeitung, Wiederanlauf und SPS-Sendepruefung.
- `Falcom.Core/AktuelleFahrtRepository.cs`: Aufrufe der Fahrtprozeduren.
- `Falcom.Core/OPC_Client_Crane.cs`: OPC-Verbindung, Lesen und Schreiben der Kranereignisse.
- `Falcom.Core/Events_FalcomToKran.cs`, `Events_Kran.cs`, `Events_LkwPlatzLeer.cs`: Telegrammfelder.
- `docs/database/FALCOM_KRAN_POSITION_RINGSTATUS_Procedures.sql`: lokale Fassung der Fahrtauswahl.
- `docs/database/FALCOM_KRAN_POSITION_RINGSTATUS.sql`: Auswahl und Fortschreibung der Unterposition.
- `docs/database/FALCOM_GetKranPositionAnfahrpunkte.sql`: Berechnung der X/Y-Anfahrpunkte.
- `docs/database/FALCOM_EVENTS_106_206_KranPositionen.sql`: Aufbereitung der Positionsdaten fuer Event 106.
- `docs/database/FALCOM_SPS_Rueckmeldefehler.sql`: Sperre und Bedienerwiederholung nach Fehlerstatus.

## Offene Verifikation vor Ort

- Installierte SQL-Definitionen mit den lokalen SQL-Skripten vergleichen, besonders Prioritaet, Rueckmeldefehler und Unterpositionen.
- Aktive Event-/OPC-Node-Konfiguration sowie SPS-Interpretation der Unterpositionsnummern pruefen.
- Wiederanlauf nach Kommunikationsverlust und Doppelsendungen mit der SPS abstimmen und gemeinsam testen.
- Verhalten bei gleichzeitig anstehendem Chargier- und Einlagerauftrag sowie bei einem blockierten Chargierauftrag testen.
- Falcom, FalcomWpf und LiveVision nur in den vor Ort vorgesehenen Instanzen und mit den jeweiligen Konfigurationen betreiben.
