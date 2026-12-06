USE [EFA]
GO

/****** Object:  StoredProcedure [dbo].[spMonthlyStatementOfOutstandingExportBillsMBL]    Script Date: 12/06/2026 ******/
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER PROC [dbo].[spMonthlyStatementOfOutstandingExportBillsMBL]
    @AsOnDate DATE
AS
    -- EXEC spMonthlyStatementOfOutstandingExportBillsMBL '2025-04-30'
    -- Note: BranchID is NOT a stored procedure parameter. It is returned in the result set
    --       grouped per BranchID so external Report Viewer filters can filter by BranchID
    --       while RDL Tablix groups sum seamlessly across all or selected branches.
BEGIN
    SET NOCOUNT ON;

    -- 1. Period Boundaries (Report Month, Previous Month End)
    DECLARE @ReportMonthEnd DATE = EOMONTH(@AsOnDate);
    DECLARE @ReportMonthStart DATE = DATEFROMPARTS(YEAR(@AsOnDate), MONTH(@AsOnDate), 1);
    DECLARE @PrevMonthEnd DATE = DATEADD(DAY, -1, @ReportMonthStart);

    -- 2. Currency Rate: MID RATE (Currency Market 1) with safe fallbacks
    DECLARE @USDMidRate DECIMAL(18, 6);
    SELECT TOP 1 @USDMidRate = ConvertFactor
    FROM [SystemManager]..CurrencyLatestRate WITH(NOLOCK)
    WHERE CurrencyCode = 'USD' AND RateFor = 'MID RATE' AND ISNULL(ConvertFactor, 0) > 0;

    IF ISNULL(@USDMidRate, 0) = 0
    BEGIN
        SELECT TOP 1 @USDMidRate = ConvertFactor
        FROM [SystemManager]..CurrencyLatestRate WITH(NOLOCK)
        WHERE CurrencyCode = 'USD' AND RateFor = 'TT CLEAN' AND ISNULL(ConvertFactor, 0) > 0;
    END;

    IF ISNULL(@USDMidRate, 0) = 0
    BEGIN
        SELECT TOP 1 @USDMidRate = ConvertFactor
        FROM [SystemManager]..CurrencyLatestRate WITH(NOLOCK)
        WHERE CurrencyCode = 'USD' AND RateFor = 'BC SELLING' AND ISNULL(ConvertFactor, 0) > 0;
    END;

    IF ISNULL(@USDMidRate, 0) = 0 SET @USDMidRate = 120.00;

    -- 3. Pure CTE pipeline (Report Builder Refresh Fields compatible - no #TempTables)
    ;WITH MidRates AS (
        SELECT
            CurrencyCode,
            COALESCE(
                MAX(CASE WHEN RateFor = 'MID RATE' AND ISNULL(ConvertFactor, 0) > 0 THEN ConvertFactor END),
                MAX(CASE WHEN RateFor = 'TT CLEAN' AND ISNULL(ConvertFactor, 0) > 0 THEN ConvertFactor END),
                MAX(CASE WHEN RateFor = 'BC SELLING' AND ISNULL(ConvertFactor, 0) > 0 THEN ConvertFactor END)
            ) AS MidRate
        FROM [SystemManager]..CurrencyLatestRate WITH(NOLOCK)
        WHERE ISNULL(IsDeleted, 0) = 0
        GROUP BY CurrencyCode
    ),
    -- Purchased bills via PurchaseDiscountForeignDocumentMaster (FDBP)
    PurchasedPDF AS (
        SELECT DISTINCT
            COALESCE(P.EBIID, C.EBIID) AS EBIID
        FROM PurchaseDiscountForeignDocumentMaster P WITH(NOLOCK)
        LEFT JOIN PurchaseDiscountForeignDocumentChild C WITH(NOLOCK)
            ON C.PDFDMID = P.PDFDMID AND ISNULL(C.IsDeleted, 0) = 0
        WHERE ISNULL(P.IsDeleted, 0) = 0
          AND ISNULL(P.IsCancelled, 0) = 0
          AND (P.LoanNumber IS NOT NULL OR ISNULL(P.DisbursedAmount, 0) > 0)
          AND CONVERT(DATE, COALESCE(P.LoanStartDate, P.ApplyDate, P.DateAdded)) <= @ReportMonthEnd
    ),
    -- Purchased bills via LoanCreation (ExportBill)
    PurchasedLoan AS (
        SELECT DISTINCT
            LN.BillNumber AS ExportBillNo
        FROM LoanCreation LN WITH(NOLOCK)
        WHERE ISNULL(LN.IsDeleted, 0) = 0
          AND LN.LoanAgainst = 'ExportBill'
          AND CONVERT(DATE, COALESCE(LN.LoanCreationDate, LN.DateAdded)) <= @ReportMonthEnd
    ),
    -- Other charges per PRSSysID allocated safely across distinct bills in that PRS (prevents multi-invoice double-counting)
    PRSOtherChargesByPRS AS (
        SELECT
            P.PRSSysID,
            P.EBIID,
            CAST(OC.ChargeAmount / NULLIF(COUNT(*) OVER (PARTITION BY P.PRSSysID), 0) AS DECIMAL(18, 4)) AS OtherChargesAmt
        FROM (
            SELECT PRSSysID, EBIID
            FROM PRSCreationInvoiceDetails WITH(NOLOCK)
            WHERE ISNULL(IsDeleted, 0) = 0
              AND NULLIF(LTRIM(RTRIM(EBIID)), '') IS NOT NULL
            UNION
            SELECT PRSSysID, EBIID
            FROM PRSCreationMaster WITH(NOLOCK)
            WHERE ISNULL(IsDeleted, 0) = 0
              AND NULLIF(LTRIM(RTRIM(EBIID)), '') IS NOT NULL
        ) P
        INNER JOIN (
            SELECT PRSSysID, SUM(ISNULL(ChargeAmount, 0)) AS ChargeAmount
            FROM PRSCreationOtherCharges WITH(NOLOCK)
            WHERE ISNULL(IsDeleted, 0) = 0
            GROUP BY PRSSysID
        ) OC ON OC.PRSSysID = P.PRSSysID
    ),
    -- Realization events from PRSCreationInvoiceDetails (Primary source: bill/invoice-level realization)
    RealizationFromPRSInv AS (
        SELECT
            PID.PRSSysID,
            PID.EBIID,
            CONVERT(DATE, COALESCE(
                NULLIF(CAST(PM.PRSDate AS DATE), '1900-01-01'),
                CAST(PID.DateAdded AS DATE),
                CAST(PM.DateAdded AS DATE)
            )) AS RealizedDate,
            SUM(ISNULL(PID.RealizedAmount, 0)) AS NetProceedsAmt,
            CASE
                WHEN SUM(ISNULL(PID.DeductedAmount, 0)) > 0
                    THEN SUM(ISNULL(PID.DeductedAmount, 0))
                ELSE MAX(
                    ISNULL(PM.ForeignBankCharge, 0)
                    + ISNULL(PM.ForeignCommission, 0)
                    + ISNULL(PM.ShortAmount, 0)
                    + ISNULL(PM.DiscountAmount, 0)
                )
            END + MAX(ISNULL(OC.OtherChargesAmt, 0)) AS OtherChargesAmt
        FROM PRSCreationInvoiceDetails PID WITH(NOLOCK)
        LEFT JOIN PRSCreationMaster PM WITH(NOLOCK)
            ON PM.PRSSysID = PID.PRSSysID
        LEFT JOIN PRSOtherChargesByPRS OC
            ON OC.PRSSysID = PID.PRSSysID AND OC.EBIID = PID.EBIID
        WHERE ISNULL(PID.IsDeleted, 0) = 0
          AND ISNULL(PM.IsDeleted, 0) = 0
          AND NULLIF(LTRIM(RTRIM(PID.EBIID)), '') IS NOT NULL
          AND CONVERT(DATE, COALESCE(
              NULLIF(CAST(PM.PRSDate AS DATE), '1900-01-01'),
              CAST(PID.DateAdded AS DATE),
              CAST(PM.DateAdded AS DATE)
          )) <= @ReportMonthEnd
        GROUP BY
            PID.PRSSysID,
            PID.EBIID,
            CONVERT(DATE, COALESCE(
                NULLIF(CAST(PM.PRSDate AS DATE), '1900-01-01'),
                CAST(PID.DateAdded AS DATE),
                CAST(PM.DateAdded AS DATE)
            ))
    ),
    -- Secondary fallback: PRSCreationMaster directly when not present in PRSCreationInvoiceDetails
    RealizationFromPRSM AS (
        SELECT
            PM.PRSSysID,
            PM.EBIID,
            CONVERT(DATE, COALESCE(NULLIF(CAST(PM.PRSDate AS DATE), '1900-01-01'), CAST(PM.DateAdded AS DATE))) AS RealizedDate,
            ISNULL(PM.ProcessReceivedAmount, 0) AS NetProceedsAmt,
            ISNULL(PM.ForeignBankCharge, 0)
                + ISNULL(PM.ForeignCommission, 0)
                + ISNULL(PM.ShortAmount, 0)
                + ISNULL(PM.DiscountAmount, 0)
                + ISNULL(OC.OtherChargesAmt, 0) AS OtherChargesAmt
        FROM PRSCreationMaster PM WITH(NOLOCK)
        LEFT JOIN PRSOtherChargesByPRS OC
            ON OC.PRSSysID = PM.PRSSysID AND OC.EBIID = PM.EBIID
        WHERE ISNULL(PM.IsDeleted, 0) = 0
          AND NULLIF(LTRIM(RTRIM(PM.EBIID)), '') IS NOT NULL
          AND NOT EXISTS (
              SELECT 1 FROM RealizationFromPRSInv I
              WHERE I.PRSSysID = PM.PRSSysID AND I.EBIID = PM.EBIID
          )
          AND CONVERT(DATE, COALESCE(NULLIF(CAST(PM.PRSDate AS DATE), '1900-01-01'), CAST(PM.DateAdded AS DATE))) <= @ReportMonthEnd
    ),
    -- Tertiary fallback: PRSCreationDistributionDetails (matches EBIID, ExportBillNo, or ExternalID)
    RealizationFromPRSDist AS (
        SELECT
            EB.EBIID,
            CONVERT(DATE, MAX(COALESCE(
                NULLIF(CAST(D.TransactionSendingTimeToCBS AS DATE), '1900-01-01'),
                NULLIF(CAST(D.Date AS DATE), '1900-01-01'),
                CAST(D.DateAdded AS DATE)
            ))) AS RealizedDate,
            CASE
                WHEN MAX(ISNULL(D.ProceedsRecvd, 0)) > 0 THEN MAX(ISNULL(D.ProceedsRecvd, 0))
                ELSE SUM(CASE WHEN D.DRCR_IND = 'C' THEN ISNULL(D.DistributedValue, 0) ELSE 0 END)
            END AS NetProceedsAmt,
            CAST(0 AS DECIMAL(18, 4)) AS OtherChargesAmt
        FROM PRSCreationDistributionDetails D WITH(NOLOCK)
        INNER JOIN ExportBillInitiationMaster EB WITH(NOLOCK)
            ON (D.BillRefNo = EB.EBIID OR D.BillRefNo = EB.ExportBillNo OR D.BillRefNo = EB.ExternalID)
           AND ISNULL(EB.IsDeleted, 0) = 0
           AND ISNULL(EB.IsCancelled, 0) = 0
        WHERE ISNULL(D.IsDeleted, 0) = 0
          AND ISNULL(D.IsReversedFromCBS, 0) = 0
          AND NULLIF(LTRIM(RTRIM(D.BillRefNo)), '') IS NOT NULL
          AND NOT EXISTS (
              SELECT 1 FROM RealizationFromPRSInv I WHERE I.EBIID = EB.EBIID AND I.PRSSysID = D.PRSSysID
          )
          AND NOT EXISTS (
              SELECT 1 FROM RealizationFromPRSM PM WHERE PM.EBIID = EB.EBIID AND PM.PRSSysID = D.PRSSysID
          )
          AND CONVERT(DATE, COALESCE(
              NULLIF(CAST(D.TransactionSendingTimeToCBS AS DATE), '1900-01-01'),
              NULLIF(CAST(D.Date AS DATE), '1900-01-01'),
              CAST(D.DateAdded AS DATE)
          )) <= @ReportMonthEnd
        GROUP BY EB.EBIID, D.PRSSysID
    ),
    -- Realization via ARV / RMT adjustment (ExportBillAgainstRMTMaster)
    RealizationFromARV AS (
        SELECT
            EB.EBIID,
            CONVERT(DATE, COALESCE(NULLIF(CAST(ARM.DocReceiveDate AS DATE), '1900-01-01'), CAST(ARM.DateAdded AS DATE))) AS RealizedDate,
            ISNULL(ARM.RMTAdjustedAmount, 0) AS NetProceedsAmt,
            CAST(0 AS DECIMAL(18, 4)) AS OtherChargesAmt
        FROM ExportBillAgainstRMTMaster ARM WITH(NOLOCK)
        INNER JOIN ExportBillInitiationMaster EB WITH(NOLOCK)
            ON EB.ExportBillNo = ARM.ExportBillNo
           AND ISNULL(EB.IsDeleted, 0) = 0
           AND ISNULL(EB.IsCancelled, 0) = 0
        WHERE ISNULL(ARM.IsDeleted, 0) = 0
          AND ISNULL(ARM.IsCancelled, 0) = 0
          AND CONVERT(DATE, COALESCE(NULLIF(CAST(ARM.DocReceiveDate AS DATE), '1900-01-01'), CAST(ARM.DateAdded AS DATE))) <= @ReportMonthEnd
    ),
    AllRealizations AS (
        SELECT EBIID, RealizedDate, NetProceedsAmt, OtherChargesAmt FROM RealizationFromPRSInv
        UNION ALL
        SELECT EBIID, RealizedDate, NetProceedsAmt, OtherChargesAmt FROM RealizationFromPRSM
        UNION ALL
        SELECT EBIID, RealizedDate, NetProceedsAmt, OtherChargesAmt FROM RealizationFromPRSDist
        UNION ALL
        SELECT EBIID, RealizedDate, NetProceedsAmt, OtherChargesAmt FROM RealizationFromARV
    ),
    BillRealizationSummary AS (
        SELECT
            EBIID,
            SUM(CASE WHEN RealizedDate <= @PrevMonthEnd THEN ISNULL(NetProceedsAmt, 0) + ISNULL(OtherChargesAmt, 0) ELSE 0 END) AS RealizedBeforeMonth,
            SUM(CASE WHEN RealizedDate BETWEEN @ReportMonthStart AND @ReportMonthEnd THEN ISNULL(NetProceedsAmt, 0) ELSE 0 END) AS MonthNetProceeds,
            SUM(CASE WHEN RealizedDate BETWEEN @ReportMonthStart AND @ReportMonthEnd THEN ISNULL(OtherChargesAmt, 0) ELSE 0 END) AS MonthOtherCharges
        FROM AllRealizations
        GROUP BY EBIID
    ),
    -- Base Foreign Export Bills (Export from Bangladesh to Foreign) with resolved BranchID
    ForeignBillsBase AS (
        SELECT
            EB.EBIID,
            COALESCE(
                NULLIF(LTRIM(RTRIM(EB.BranchID)), ''),
                NULLIF(LTRIM(RTRIM(GL.BankBranchID)), ''),
                NULLIF(LTRIM(RTRIM(GL.ADBranchID)), ''),
                ''
            ) AS BranchID,
            CONVERT(DATE, COALESCE(
                NULLIF(CAST(EB.BillGenerationDate AS DATE), '1900-01-01'),
                NULLIF(CAST(EB.ISSUE_DT AS DATE), '1900-01-01'),
                NULLIF(CAST(EB.DocReceiveDate AS DATE), '1900-01-01'),
                CAST(EB.DateAdded AS DATE)
            )) AS BillDate,
            CONVERT(DATE, COALESCE(
                TRY_CONVERT(DATE, EB.ShipmentDate),
                TRY_CONVERT(DATE, EB.SHIPMENT_DATE),
                EB.BASE_DATE,
                EB.BillGenerationDate,
                EB.DocReceiveDate,
                EB.DateAdded
            )) AS BaseDateForAging,
            -- Sight vs Usance classification
            CASE
                WHEN ISNULL(EB.TENOR_DAYS, 0) > 0
                  OR ISNULL(EB.TenorType, '') LIKE '%Deferred%'
                  OR ISNULL(EB.TenorType, '') LIKE '%Usance%'
                  OR ISNULL(TT.DisplayCode, '') LIKE '%Deferred%'
                  OR ISNULL(TT.DisplayCode, '') LIKE '%Usance%'
                  OR ISNULL(BN.DisplayCode, '') LIKE '%Usance%'
                  OR ISNULL(BN.DisplayCode, '') LIKE '%Deferred%'
                THEN 'Usance'
                ELSE 'Sight'
            END AS TenorCat,
            -- Purchase vs Collection classification
            CASE
                WHEN PDF.EBIID IS NOT NULL
                  OR PLN.ExportBillNo IS NOT NULL
                  OR ISNULL(EB.BILL_PUR_AMT, 0) > 0
                  OR ISNULL(EB.ExportBillType, '') LIKE '%PUR%'
                THEN 1
                ELSE 0
            END AS IsPurchased,
            -- Conversion factor to Equiv. USD in Millions (MID RATE)
            CASE
                WHEN COALESCE(NULLIF(LTRIM(RTRIM(EB.CURRENCY_CODE)), ''), NULLIF(LTRIM(RTRIM(EB.BILL_CCY)), ''), 'USD') = 'USD'
                    THEN CAST(1.0 / 1000000.0 AS DECIMAL(18, 12))
                ELSE CAST((ISNULL(MR.MidRate, 1.0) / NULLIF(@USDMidRate, 0)) / 1000000.0 AS DECIMAL(18, 12))
            END AS FactorToUSDMillion,
            ISNULL(EB.ExportBillAmount, 0) AS BillAmountOrig,
            ISNULL(RS.RealizedBeforeMonth, 0) AS RealizedBeforeMonthOrig,
            ISNULL(RS.MonthNetProceeds, 0) AS MonthNetProceedsOrig,
            ISNULL(RS.MonthOtherCharges, 0) AS MonthOtherChargesOrig
        FROM ExportBillInitiationMaster EB WITH(NOLOCK)
        LEFT JOIN MasterDoc MD WITH(NOLOCK) ON MD.MasterDocID = EB.MasterDocID AND ISNULL(MD.IsDeleted, 0) = 0
        LEFT JOIN GroupLC GL WITH(NOLOCK) ON GL.GroupSysID = MD.GroupSysID AND ISNULL(GL.IsDeleted, 0) = 0
        LEFT JOIN [SystemManager]..EntityFixedVariables TT WITH(NOLOCK) ON TT.EntityID = EB.TenorType
        LEFT JOIN [SystemManager]..EntityFixedVariables BN WITH(NOLOCK) ON BN.EntityID = EB.BillNature
        LEFT JOIN MidRates MR ON MR.CurrencyCode = COALESCE(NULLIF(LTRIM(RTRIM(EB.CURRENCY_CODE)), ''), NULLIF(LTRIM(RTRIM(EB.BILL_CCY)), ''), 'USD')
        LEFT JOIN PurchasedPDF PDF ON PDF.EBIID = EB.EBIID
        LEFT JOIN PurchasedLoan PLN ON PLN.ExportBillNo = EB.ExportBillNo
        LEFT JOIN BillRealizationSummary RS ON RS.EBIID = EB.EBIID
        WHERE ISNULL(EB.IsDeleted, 0) = 0
          AND ISNULL(EB.IsCancelled, 0) = 0
          AND NULLIF(LTRIM(RTRIM(EB.ExportBillNo)), '') IS NOT NULL
          AND ISNULL(EB.ExportBillAmount, 0) > 0
          AND CONVERT(DATE, COALESCE(
              NULLIF(CAST(EB.BillGenerationDate AS DATE), '1900-01-01'),
              NULLIF(CAST(EB.ISSUE_DT AS DATE), '1900-01-01'),
              NULLIF(CAST(EB.DocReceiveDate AS DATE), '1900-01-01'),
              CAST(EB.DateAdded AS DATE)
          )) <= @ReportMonthEnd
    ),
    -- Per-bill Opening, Addition, Realization (Net & Charges), Closing in USD Millions
    BillPosition AS (
        SELECT
            B.BranchID,
            B.EBIID,
            B.TenorCat,
            B.IsPurchased,
            CASE WHEN DATEDIFF(DAY, B.BaseDateForAging, @ReportMonthEnd) < 0 THEN 0 ELSE DATEDIFF(DAY, B.BaseDateForAging, @ReportMonthEnd) END AS AgeDays,
            Calc.OpeningUSD_M,
            Calc.AdditionUSD_M,
            Calc.MonthRealizedNetUSD_M,
            Calc.MonthRealizedChgUSD_M,
            Calc.MonthRealizedTotalUSD_M,
            (Calc.OpeningUSD_M + Calc.AdditionUSD_M - Calc.MonthRealizedTotalUSD_M) AS ClosingUSD_M
        FROM ForeignBillsBase B
        CROSS APPLY (
            SELECT
                BillUSD_M = B.BillAmountOrig * B.FactorToUSDMillion,
                PrevRealizedUSD_M = CASE
                    WHEN B.RealizedBeforeMonthOrig > B.BillAmountOrig THEN B.BillAmountOrig * B.FactorToUSDMillion
                    ELSE B.RealizedBeforeMonthOrig * B.FactorToUSDMillion
                END,
                RawNetUSD_M = B.MonthNetProceedsOrig * B.FactorToUSDMillion,
                RawChgUSD_M = B.MonthOtherChargesOrig * B.FactorToUSDMillion
        ) BaseM
        CROSS APPLY (
            SELECT
                OpeningUSD_M = CASE
                    WHEN B.BillDate <= @PrevMonthEnd AND BaseM.BillUSD_M > BaseM.PrevRealizedUSD_M
                        THEN BaseM.BillUSD_M - BaseM.PrevRealizedUSD_M
                    ELSE CAST(0 AS DECIMAL(18, 8))
                END,
                AdditionUSD_M = CASE
                    WHEN B.BillDate BETWEEN @ReportMonthStart AND @ReportMonthEnd
                        THEN BaseM.BillUSD_M
                    ELSE CAST(0 AS DECIMAL(18, 8))
                END
        ) OpenAdd
        CROSS APPLY (
            SELECT
                AvailableUSD_M = OpenAdd.OpeningUSD_M + OpenAdd.AdditionUSD_M,
                RawTotalRealUSD_M = BaseM.RawNetUSD_M + BaseM.RawChgUSD_M
        ) Avail
        CROSS APPLY (
            SELECT
                OpeningUSD_M = OpenAdd.OpeningUSD_M,
                AdditionUSD_M = OpenAdd.AdditionUSD_M,
                MonthRealizedTotalUSD_M = CASE
                    WHEN Avail.RawTotalRealUSD_M > Avail.AvailableUSD_M THEN Avail.AvailableUSD_M
                    ELSE Avail.RawTotalRealUSD_M
                END,
                MonthRealizedChgUSD_M = CASE
                    WHEN Avail.RawTotalRealUSD_M > Avail.AvailableUSD_M THEN
                        CASE WHEN BaseM.RawChgUSD_M > Avail.AvailableUSD_M THEN Avail.AvailableUSD_M ELSE BaseM.RawChgUSD_M END
                    ELSE BaseM.RawChgUSD_M
                END,
                MonthRealizedNetUSD_M = CASE
                    WHEN Avail.RawTotalRealUSD_M > Avail.AvailableUSD_M THEN
                        CASE WHEN Avail.AvailableUSD_M > BaseM.RawChgUSD_M THEN Avail.AvailableUSD_M - BaseM.RawChgUSD_M ELSE CAST(0 AS DECIMAL(18, 8)) END
                    ELSE BaseM.RawNetUSD_M
                END
        ) Calc
    ),
    -- Aggregate Table 1 totals per BranchID (high precision so RDL SUM has zero rounding drift)
    T1ByBranch AS (
        SELECT
            BranchID,
            CAST(SUM(CASE WHEN TenorCat = 'Sight' THEN OpeningUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS R1_Sight,
            CAST(SUM(CASE WHEN TenorCat = 'Usance' THEN OpeningUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS R1_Usance,
            CAST(SUM(CASE WHEN TenorCat = 'Sight' THEN AdditionUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS R2_Sight,
            CAST(SUM(CASE WHEN TenorCat = 'Usance' THEN AdditionUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS R2_Usance,
            CAST(SUM(CASE WHEN TenorCat = 'Sight' THEN MonthRealizedNetUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS R3a_Sight,
            CAST(SUM(CASE WHEN TenorCat = 'Usance' THEN MonthRealizedNetUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS R3a_Usance,
            CAST(SUM(CASE WHEN TenorCat = 'Sight' THEN MonthRealizedChgUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS R3b_Sight,
            CAST(SUM(CASE WHEN TenorCat = 'Usance' THEN MonthRealizedChgUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS R3b_Usance,
            CAST(SUM(CASE WHEN TenorCat = 'Sight' AND IsPurchased = 0 THEN ClosingUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS R4a_Sight,
            CAST(SUM(CASE WHEN TenorCat = 'Usance' AND IsPurchased = 0 THEN ClosingUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS R4a_Usance,
            CAST(SUM(CASE WHEN TenorCat = 'Sight' AND IsPurchased = 1 THEN ClosingUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS R4b_Sight,
            CAST(SUM(CASE WHEN TenorCat = 'Usance' AND IsPurchased = 1 THEN ClosingUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS R4b_Usance
        FROM BillPosition
        GROUP BY BranchID

        UNION ALL

        -- Fallback empty row if no bills exist for the period so statement layout still renders
        SELECT
            CAST('' AS VARCHAR(50)),
            CAST(0 AS DECIMAL(18, 6)), CAST(0 AS DECIMAL(18, 6)),
            CAST(0 AS DECIMAL(18, 6)), CAST(0 AS DECIMAL(18, 6)),
            CAST(0 AS DECIMAL(18, 6)), CAST(0 AS DECIMAL(18, 6)),
            CAST(0 AS DECIMAL(18, 6)), CAST(0 AS DECIMAL(18, 6)),
            CAST(0 AS DECIMAL(18, 6)), CAST(0 AS DECIMAL(18, 6)),
            CAST(0 AS DECIMAL(18, 6)), CAST(0 AS DECIMAL(18, 6))
        WHERE NOT EXISTS (SELECT 1 FROM BillPosition)
    ),
    -- Aggregate Table 2 Maturity / Aging buckets per BranchID (Rule A: Bangladesh Bank 120-day / 4-month rule)
    T2ByBranch AS (
        SELECT
            BranchID,
            CAST(SUM(CASE WHEN ClosingUSD_M > 0 AND AgeDays <= 30 THEN ClosingUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS M1_Curr,
            CAST(SUM(CASE WHEN ClosingUSD_M > 0 AND AgeDays BETWEEN 31 AND 60 THEN ClosingUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS M2_Curr,
            CAST(SUM(CASE WHEN ClosingUSD_M > 0 AND AgeDays BETWEEN 61 AND 90 THEN ClosingUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS M3_Curr,
            CAST(SUM(CASE WHEN ClosingUSD_M > 0 AND AgeDays BETWEEN 91 AND 120 THEN ClosingUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS M4_Curr,
            CAST(SUM(CASE WHEN ClosingUSD_M > 0 AND AgeDays BETWEEN 121 AND 150 THEN ClosingUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS M5_Over,
            CAST(SUM(CASE WHEN ClosingUSD_M > 0 AND AgeDays BETWEEN 151 AND 180 THEN ClosingUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS M6_Over,
            CAST(SUM(CASE WHEN ClosingUSD_M > 0 AND AgeDays > 180 THEN ClosingUSD_M ELSE 0 END) AS DECIMAL(18, 6)) AS M7_Over
        FROM BillPosition
        GROUP BY BranchID

        UNION ALL

        SELECT
            CAST('' AS VARCHAR(50)),
            CAST(0 AS DECIMAL(18, 6)), CAST(0 AS DECIMAL(18, 6)), CAST(0 AS DECIMAL(18, 6)), CAST(0 AS DECIMAL(18, 6)),
            CAST(0 AS DECIMAL(18, 6)), CAST(0 AS DECIMAL(18, 6)), CAST(0 AS DECIMAL(18, 6))
        WHERE NOT EXISTS (SELECT 1 FROM BillPosition)
    ),
    FinalRows AS (
        -- ==================== TABLE 1 (Per BranchID) ====================
        SELECT BranchID, 'TABLE1' AS SectionType, 1 AS RowOrder, '1' AS RowCode,
            '1. Value of Outstanding Export Bills as on the last day of previous month.' AS Particulars,
            ISNULL(R1_Sight, 0) AS Col1Amount, ISNULL(R1_Usance, 0) AS Col2Amount,
            ISNULL(R1_Sight, 0) + ISNULL(R1_Usance, 0) AS TotalAmount, CAST(0 AS BIT) AS IsBold
        FROM T1ByBranch

        UNION ALL
        SELECT BranchID, 'TABLE1', 2, '2',
            '2. Value of all export bills purchased or sent on collection basis during the month under report.',
            ISNULL(R2_Sight, 0), ISNULL(R2_Usance, 0),
            ISNULL(R2_Sight, 0) + ISNULL(R2_Usance, 0), CAST(0 AS BIT)
        FROM T1ByBranch

        UNION ALL
        SELECT BranchID, 'TABLE1', 3, '3',
            '3. Original (Correspondent) Export Bills Amount which are sent for realization.',
            ISNULL(R3a_Sight, 0) + ISNULL(R3b_Sight, 0), ISNULL(R3a_Usance, 0) + ISNULL(R3b_Usance, 0),
            (ISNULL(R3a_Sight, 0) + ISNULL(R3b_Sight, 0)) + (ISNULL(R3a_Usance, 0) + ISNULL(R3b_Usance, 0)), CAST(0 AS BIT)
        FROM T1ByBranch

        UNION ALL
        SELECT BranchID, 'TABLE1', 4, '3a',
            '    a) Export proceeds realised during the month under report against bills mentioned in items Nos. 1 & 2',
            ISNULL(R3a_Sight, 0), ISNULL(R3a_Usance, 0),
            ISNULL(R3a_Sight, 0) + ISNULL(R3a_Usance, 0), CAST(0 AS BIT)
        FROM T1ByBranch

        UNION ALL
        SELECT BranchID, 'TABLE1', 5, '3b',
            '    b) Other Charges such as bank charge, commission, brokerage etc.',
            ISNULL(R3b_Sight, 0), ISNULL(R3b_Usance, 0),
            ISNULL(R3b_Sight, 0) + ISNULL(R3b_Usance, 0), CAST(0 AS BIT)
        FROM T1ByBranch

        UNION ALL
        SELECT BranchID, 'TABLE1', 6, '4',
            '4. Total outstanding export bills as on the last day of the month under report:',
            ISNULL(R4a_Sight, 0) + ISNULL(R4b_Sight, 0), ISNULL(R4a_Usance, 0) + ISNULL(R4b_Usance, 0),
            (ISNULL(R4a_Sight, 0) + ISNULL(R4b_Sight, 0)) + (ISNULL(R4a_Usance, 0) + ISNULL(R4b_Usance, 0)), CAST(1 AS BIT)
        FROM T1ByBranch

        UNION ALL
        SELECT BranchID, 'TABLE1', 7, '4a',
            '    a) Export proceeds due against all bills received from customers on collection basis.',
            ISNULL(R4a_Sight, 0), ISNULL(R4a_Usance, 0),
            ISNULL(R4a_Sight, 0) + ISNULL(R4a_Usance, 0), CAST(0 AS BIT)
        FROM T1ByBranch

        UNION ALL
        SELECT BranchID, 'TABLE1', 8, '4b',
            '    b) All export bills purchased from customers for which proceeds not yet credited to Authorised Dealer''s account abroad.',
            ISNULL(R4b_Sight, 0), ISNULL(R4b_Usance, 0),
            ISNULL(R4b_Sight, 0) + ISNULL(R4b_Usance, 0), CAST(0 AS BIT)
        FROM T1ByBranch

        UNION ALL
        SELECT BranchID, 'TABLE1', 9, 'TOT1',
            'Total (a+b)',
            ISNULL(R4a_Sight, 0) + ISNULL(R4b_Sight, 0), ISNULL(R4a_Usance, 0) + ISNULL(R4b_Usance, 0),
            (ISNULL(R4a_Sight, 0) + ISNULL(R4b_Sight, 0)) + (ISNULL(R4a_Usance, 0) + ISNULL(R4b_Usance, 0)), CAST(1 AS BIT)
        FROM T1ByBranch

        -- ==================== TABLE 2 (Per BranchID, Rule A: 120-Day / 4-Month Aging) ====================
        UNION ALL
        SELECT BranchID, 'TABLE2', 1, 'M1', '1st month following the month under report', ISNULL(M1_Curr, 0), CAST(0 AS DECIMAL(18, 6)), ISNULL(M1_Curr, 0), CAST(0 AS BIT) FROM T2ByBranch
        UNION ALL
        SELECT BranchID, 'TABLE2', 2, 'M2', '2nd month following the month under report', ISNULL(M2_Curr, 0), CAST(0 AS DECIMAL(18, 6)), ISNULL(M2_Curr, 0), CAST(0 AS BIT) FROM T2ByBranch
        UNION ALL
        SELECT BranchID, 'TABLE2', 3, 'M3', '3rd month following the month under report', ISNULL(M3_Curr, 0), CAST(0 AS DECIMAL(18, 6)), ISNULL(M3_Curr, 0), CAST(0 AS BIT) FROM T2ByBranch
        UNION ALL
        SELECT BranchID, 'TABLE2', 4, 'M4', '4th month following the month under report', ISNULL(M4_Curr, 0), CAST(0 AS DECIMAL(18, 6)), ISNULL(M4_Curr, 0), CAST(0 AS BIT) FROM T2ByBranch
        UNION ALL
        SELECT BranchID, 'TABLE2', 5, 'M5', '5th month following the month under report', CAST(0 AS DECIMAL(18, 6)), ISNULL(M5_Over, 0), ISNULL(M5_Over, 0), CAST(0 AS BIT) FROM T2ByBranch
        UNION ALL
        SELECT BranchID, 'TABLE2', 6, 'M6', '6th month following the month under report', CAST(0 AS DECIMAL(18, 6)), ISNULL(M6_Over, 0), ISNULL(M6_Over, 0), CAST(0 AS BIT) FROM T2ByBranch
        UNION ALL
        SELECT BranchID, 'TABLE2', 7, 'M7', 'After 6th month following the month under report', CAST(0 AS DECIMAL(18, 6)), ISNULL(M7_Over, 0), ISNULL(M7_Over, 0), CAST(0 AS BIT) FROM T2ByBranch
        UNION ALL
        SELECT BranchID, 'TABLE2', 8, 'TOT2', 'Total:',
            ISNULL(M1_Curr, 0) + ISNULL(M2_Curr, 0) + ISNULL(M3_Curr, 0) + ISNULL(M4_Curr, 0),
            ISNULL(M5_Over, 0) + ISNULL(M6_Over, 0) + ISNULL(M7_Over, 0),
            ISNULL(M1_Curr, 0) + ISNULL(M2_Curr, 0) + ISNULL(M3_Curr, 0) + ISNULL(M4_Curr, 0) + ISNULL(M5_Over, 0) + ISNULL(M6_Over, 0) + ISNULL(M7_Over, 0),
            CAST(1 AS BIT)
        FROM T2ByBranch
    )
    SELECT
        F.SectionType,
        F.RowOrder,
        F.RowCode,
        F.Particulars,
        F.Col1Amount,
        F.Col2Amount,
        F.TotalAmount,
        F.IsBold,
        @ReportMonthEnd AS ReportAsOnDate,
        CAST(@USDMidRate AS DECIMAL(18, 4)) AS USDMidRate,
        F.BranchID,
        ISNULL(BPB.BranchName, '') AS BranchName
    FROM FinalRows F
    LEFT JOIN [SystemManager]..BankProfileBranch BPB WITH(NOLOCK) ON BPB.BranchID = F.BranchID
    ORDER BY F.SectionType ASC, F.RowOrder ASC, F.BranchID ASC;
END
GO
