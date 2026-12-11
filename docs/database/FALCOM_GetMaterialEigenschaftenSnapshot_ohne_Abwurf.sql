-- Aktualisiert nur den Event-105-Snapshot; keine Tabellen oder OPC-Konfigurationen werden geaendert.
CREATE OR ALTER PROCEDURE dbo.FALCOM_GetMaterialEigenschaftenSnapshot
AS
BEGIN
   SET NOCOUNT ON;

   SELECT
      ArrayIndex = CONVERT(int, m.ID),
      iID = CONVERT(int, m.ID),
      Mat_Name = CONVERT(nvarchar(128), COALESCE(m.MaterialName, N'')),
      Datum_Zeit = CONVERT(datetime2(0), COALESCE(m.Datum_Zeit, SYSUTCDATETIME())),
      diMasseGattMin = CONVERT(int, COALESCE(m.diMasseGattMin, 0)),
      diZeitAbtippen = CONVERT(int, COALESCE(m.diZeitAbtippen, 0)),
      diMasseVorAbtippen = CONVERT(int, COALESCE(m.diMasseVorAbtippen, 0)),
      diMasseTol_pos = CONVERT(int, COALESCE(m.diMasseTol_pos, 0)),
      diMasseTol_neg = CONVERT(int, COALESCE(m.diMasseTol_neg, 0)),
      rKraftStufenPro100Kg = CONVERT(real, COALESCE(m.rKraftStufenPro100Kg, 0)),
      xNachfassenMag_Aus = CONVERT(bit, COALESCE(m.xNachfassenMag_Aus, 0)),
      xNachfassenMag_Dauernd = CONVERT(bit, COALESCE(m.xNachfassenMag_Dauernd, 0)),
      xKreislauf = CONVERT(bit, COALESCE(m.xKreislauf, 0))
   FROM dbo.FALCOM_MATERIAL AS m
   WHERE m.ID BETWEEN 1 AND 20
   ORDER BY m.ID;
END;
