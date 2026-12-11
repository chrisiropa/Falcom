SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.FALCOM_CompleteFahrtQuelleLeer
   @AuftragsNummer bigint,
   @AuftragTeilfahrt bigint,
   @KranQuelle nvarchar(128),
   @KranZiel nvarchar(128),
   @IstGewichtKg decimal(18,3),
   @Status int,
   @AenderungsZaehler int
AS
BEGIN
   SET NOCOUNT ON;
   SET XACT_ABORT ON;

   DECLARE @FahrtID bigint, @AuftragID bigint, @Typ nvarchar(30), @Teilfahrt int;
   DECLARE @QuelleID bigint, @ZielID bigint;
   DECLARE @Jetzt datetime = GETDATE();
   DECLARE @Grund nvarchar(200);
   DECLARE @Quellbezeichnung nvarchar(128);
   DECLARE @Result table
   (
      Completed bit, Reason nvarchar(300), AktuelleFahrtID bigint, AuftragID bigint,
      AuftragTeilfahrt int, AuftragsTyp nvarchar(30), IstMengeKg decimal(18,3)
   );

   BEGIN TRY
      BEGIN TRANSACTION;
      SELECT TOP (1) @FahrtID = ID, @AuftragID = AuftragID, @Typ = AuftragsTyp,
         @Teilfahrt = AuftragTeilfahrt, @QuelleID = QuellePositionID, @ZielID = ZielPositionID
      FROM dbo.FALCOM_AKTUELLE_FAHRT WITH (UPDLOCK, HOLDLOCK)
      ORDER BY ID;

      IF @FahrtID IS NULL OR @Typ NOT IN (N'EINLAGERN', N'CHARGIEREN')
         OR @Teilfahrt IS NULL OR @Teilfahrt <> @AuftragTeilfahrt
         OR (@Typ = N'CHARGIEREN' AND @AuftragID <> @AuftragsNummer)
      BEGIN
         ROLLBACK TRANSACTION;
         SELECT CAST(0 AS bit) AS Completed, N'QuelleLeer: Keine passende aktuelle Fahrt gefunden; keine Aenderung vorgenommen.' AS Reason;
         RETURN;
      END;

      SELECT @Quellbezeichnung = NULLIF(LTRIM(RTRIM(Bezeichnung)), N'')
      FROM dbo.FALCOM_KRAN_POSITION WHERE ID = @QuelleID;
      SET @Grund = CONCAT(N'Quelle ', COALESCE(@Quellbezeichnung, CONVERT(nvarchar(30), @QuelleID), NULLIF(@KranQuelle, N''), N'unbekannt'), N' ist leer.');

      INSERT INTO @Result
      EXEC dbo.FALCOM_CompleteAktuelleFahrt
         @AuftragsNummer = @AuftragsNummer, @AuftragTeilfahrt = @AuftragTeilfahrt,
         @KranQuelle = @KranQuelle, @KranZiel = @KranZiel, @IstGewichtKg = @IstGewichtKg,
         @Status = @Status, @AenderungsZaehler = @AenderungsZaehler;

      IF NOT EXISTS (SELECT 1 FROM @Result WHERE Completed = 1 AND AktuelleFahrtID = @FahrtID)
      BEGIN
         ROLLBACK TRANSACTION;
         SELECT * FROM @Result;
         RETURN;
      END;

      IF @Typ = N'EINLAGERN'
      BEGIN
         UPDATE dbo.FALCOM_EINLAGER_AUFTRAG
            SET DatumZeitFertig = COALESCE(DatumZeitFertig, @Jetzt),
                Bemerkung = LEFT(CONCAT(@Grund, N' ', COALESCE(Bemerkung, N'')), 500)
          WHERE ID = @AuftragID AND DatumZeitFertig IS NULL;
         IF @@ROWCOUNT <> 1 THROW 51000, 'Einlagerauftrag konnte nicht abgeschlossen werden.', 1;

         UPDATE dbo.FALCOM_EINLAGER_AUFTRAG_PRODUKTION
            SET Status = N'FERTIG', FertigDatumZeit = COALESCE(FertigDatumZeit, @Jetzt),
                GrundFahrtende = N'REGULAER'
          WHERE EinlagerAuftragID = @AuftragID;

         UPDATE dbo.FALCOM_EINLAGER_AUFTRAG_PRODUKTION_DETAIL
            SET Bemerkung = LEFT(CONCAT(@Grund, N' Einlagerauftrag regulaer abgeschlossen.'), 500)
          WHERE LagerAuftragID = @AuftragID
            AND HubNr = (SELECT MAX(HubNr) FROM dbo.FALCOM_EINLAGER_AUFTRAG_PRODUKTION_DETAIL WHERE LagerAuftragID = @AuftragID);
         IF @@ROWCOUNT <> 1 THROW 51002, 'Einlager-Teilfahrt konnte nicht dokumentiert werden.', 1;
      END
      ELSE
      BEGIN
         UPDATE dbo.FALCOM_AUFTRAG
            SET Status = N'ABGEBROCHEN', Gesperrt = 1,
                FertigDatumZeit = COALESCE(FertigDatumZeit, @Jetzt), GeaendertDatumZeit = @Jetzt,
                Bemerkung = LEFT(CONCAT(@Grund, N' Bedienerentscheidung erforderlich. ', COALESCE(Bemerkung, N'')), 1024)
          WHERE ID = @AuftragID;
         IF @@ROWCOUNT <> 1 THROW 51001, 'Chargierauftrag konnte nicht abgebrochen werden.', 1;

         UPDATE dbo.FALCOM_AUFTRAG_PRODUKTION
            SET Status = N'ABGEBROCHEN', FertigDatumZeit = COALESCE(FertigDatumZeit, @Jetzt),
                GrundFahrtende = N'QUELLE_LEER',
                Bemerkung = LEFT(CONCAT(@Grund, N' Bedienerentscheidung erforderlich. ', COALESCE(Bemerkung, N'')), 1024)
          WHERE AuftragID = @AuftragID
            AND (Status <> N'FERTIG' OR (QuelleKranPositionID = @QuelleID AND ZielKranPositionID = @ZielID));
         IF @@ROWCOUNT = 0 THROW 51003, 'Chargierproduktion konnte nicht dokumentiert werden.', 1;
      END;

      INSERT INTO dbo.FALCOM_KRAN_COMMAND_LOG
         (AktuelleFahrtID, Modus, Quelle, Ziel, IstMengeKg, Meldung, Erfolgreich)
      VALUES
         (@FahrtID, N'QUELLE_LEER', @KranQuelle, @KranZiel, @IstGewichtKg,
          CONCAT(@Grund, N' Auftrag=', @AuftragID, N', Typ=', @Typ, N', Teilfahrt=', @Teilfahrt,
             CASE WHEN @Typ = N'CHARGIEREN' THEN N'. Chargierauftrag abgebrochen; Bedienerentscheidung erforderlich.' ELSE N'. Einlagerauftrag regulaer abgeschlossen.' END),
          1);

      UPDATE @Result SET Reason = CASE WHEN @Typ = N'EINLAGERN'
         THEN N'QuelleLeer=1: Teilfahrt historisiert und Einlagerauftrag regulaer abgeschlossen.'
         ELSE N'QuelleLeer=1: Teilfahrt historisiert, Chargierauftrag abgebrochen und gesperrt; Bedienerentscheidung erforderlich.' END;
      COMMIT TRANSACTION;
      SELECT * FROM @Result;
   END TRY
   BEGIN CATCH
      IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
      THROW;
   END CATCH;
END;
GO
