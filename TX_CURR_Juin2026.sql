/* ============================================================================
   Indicateur : TX_CURR (MER 2.8) - "Number of adults and children currently
   receiving antiretroviral therapy (ART)"
   Base de donnees : DAMA
   Periode : Juin 2026 (fin de periode = 30/06/2026)

   Definition MER 2.8 (p.132-133) :
     - Compter les patients qui recoivent actuellement l'ART a la fin de la
       periode de reporting.
     - Un patient n'ayant pas recu d'ARV depuis plus de 28 jours (4 semaines)
       apres la date ou ses medicaments auraient du etre renouveles n'est PAS
       compte (regle d'interruption de traitement - IIT).
     - Les patients multi-mois (MMD) comptent s'ils ont recu assez d'ARV pour
       couvrir au moins jusqu'a la fin de la periode.
     - Les patients decedes, arretes ou transferes-out sont exclus.
     - Les patients nouvellement initiés/transferes-in pendant la periode sont
       inclus.

   Tables DAMA utilisees :
     - ARTVisit    : visites/dispensations ART (TransDate, NumberOfDays,
                      DrugNextAppointmentDate, PatientStatus, DiedStatus,
                      TransferType, DefaulterOutCome)
     - ARTBaseline : dossier patient (Reference, ARTCode, EnrollentDate,
                      SiteCode)

   IMPORTANT : Les valeurs exactes stockees dans PatientStatus / DiedStatus /
   TransferType / DefaulterOutCome dependent des listes de codes utilisees
   sur le site DAMA (ce ne sont pas des enum documentes dans le dictionnaire
   de donnees). Avant d'utiliser ce script en production, executer la
   requete de diagnostic tout en bas du fichier pour verifier/adapter les
   valeurs comparees dans le filtre WHERE ci-dessous.
============================================================================ */

DECLARE @ReportEndDate DATE = '2026-06-30';   -- fin du mois de juin 2026
DECLARE @GraceDays     INT  = 28;             -- seuil IIT (MER 2.8)

WITH LastVisit AS (
    /* Derniere visite/dispensation de chaque patient, au plus tard a la
       date de fin de periode */
    SELECT
        v.ARTCode,
        v.BaselineCode,
        v.SiteCode,
        v.TransDate,
        v.NumberOfDays,
        v.DrugNextAppointmentDate,
        v.PatientStatus,
        v.DiedStatus,
        v.TransferType,
        v.DefaulterOutCome,
        ROW_NUMBER() OVER (
            PARTITION BY v.ARTCode
            ORDER BY v.TransDate DESC, v.DateAdded DESC
        ) AS rn
    FROM dbo.ARTVisit v
    WHERE v.IsDeleted = 0
      AND v.TransDate <= @ReportEndDate
),
CurrentStatus AS (
    SELECT
        lv.*,
        /* Date jusqu'a laquelle les ARV donnes a la derniere visite
           couvrent le patient. On privilegie DrugNextAppointmentDate
           (rendez-vous prevu) si renseigne, sinon TransDate + NumberOfDays */
        COALESCE(
            lv.DrugNextAppointmentDate,
            DATEADD(DAY, lv.NumberOfDays, lv.TransDate)
        ) AS DrugCoverageEndDate
    FROM LastVisit lv
    WHERE lv.rn = 1
)
SELECT
    COUNT(DISTINCT cs.ARTCode) AS NombrePatientsSousTraitement_Juin2026
FROM CurrentStatus cs
INNER JOIN dbo.ARTBaseline b
    ON b.Reference = cs.BaselineCode
   AND b.IsDeleted = 0
   AND b.EnrollentDate <= @ReportEndDate      -- deja inscrit avant/pendant juin 2026
WHERE
    /* Regle IIT : pas plus de 28 jours sans retrait d'ARV a la date de fin */
    cs.DrugCoverageEndDate >= DATEADD(DAY, -@GraceDays, @ReportEndDate)

    /* Exclusion : deces */
    AND (cs.DiedStatus IS NULL OR cs.DiedStatus = '')

    /* Exclusion : transfert vers un autre site (a adapter selon les codes reels) */
    AND (cs.TransferType IS NULL OR cs.TransferType NOT IN ('Transfer Out', 'TO'))

    /* Exclusion : arret de traitement / patient "stopped" (a adapter selon les codes reels) */
    AND (cs.DefaulterOutCome IS NULL OR cs.DefaulterOutCome NOT IN ('Stopped', 'Died'))
    AND (cs.PatientStatus IS NULL OR cs.PatientStatus NOT IN ('Died', 'Stopped', 'Transferred Out'));


/* ============================================================================
   REQUETE DE DIAGNOSTIC : a executer AVANT le script ci-dessus pour lister
   les valeurs reellement presentes dans la base et ajuster les filtres
   PatientStatus / DiedStatus / TransferType / DefaulterOutCome.
============================================================================ */
-- SELECT DISTINCT PatientStatus     FROM dbo.ARTVisit;
-- SELECT DISTINCT DiedStatus        FROM dbo.ARTVisit;
-- SELECT DISTINCT TransferType      FROM dbo.ARTVisit;
-- SELECT DISTINCT DefaulterOutCome  FROM dbo.ARTVisit;


/* ============================================================================
   VARIANTE : detail par patient (utile pour audit / verification manuelle)
============================================================================ */
-- Retirer le SELECT COUNT ci-dessus et remplacer par :
-- SELECT cs.ARTCode, cs.SiteCode, cs.TransDate, cs.DrugCoverageEndDate,
--        cs.PatientStatus, cs.DiedStatus, cs.TransferType, cs.DefaulterOutCome
-- FROM CurrentStatus cs
-- INNER JOIN dbo.ARTBaseline b ON b.Reference = cs.BaselineCode AND b.IsDeleted = 0
-- WHERE cs.DrugCoverageEndDate >= DATEADD(DAY, -@GraceDays, @ReportEndDate)
--   AND (cs.DiedStatus IS NULL OR cs.DiedStatus = '')
--   AND (cs.TransferType IS NULL OR cs.TransferType NOT IN ('Transfer Out', 'TO'))
--   AND (cs.DefaulterOutCome IS NULL OR cs.DefaulterOutCome NOT IN ('Stopped', 'Died'))
-- ORDER BY cs.ARTCode;
