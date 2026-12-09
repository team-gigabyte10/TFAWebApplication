USE EFA
GO

CREATE OR ALTER PROC [dbo].[spRPT_PCRegisterPBL]
	@FromDate DATE,
	@ToDate DATE
AS
	-- EXEC spRPT_PCRegisterPBL '2024-01-01', '2026-10-27'
BEGIN
	SET NOCOUNT ON;

	DECLARE @USDRate DECIMAL(18, 4);
	SELECT TOP 1 @USDRate = ConvertFactor
	FROM SystemManager..CurrencyLatestRate WITH(NOLOCK)
	WHERE RateFor = 'BC SELLING' AND CurrencyCode = 'USD' AND ISNULL(ConvertFactor, 0) > 0;

	IF ISNULL(@USDRate, 0) = 0
		SET @USDRate = 1;

	SELECT
		BPB.BranchName																AS BranchName,
		CPM.CustomerName															AS CustomerName,
		CAST(ISNULL(PCM.PCDisburseDate, PCM.PCCreationDate) AS DATE)				AS DisburseDate,
		PCM.AdditionalFilter														AS PCNumber,
		GLC.GroupRefNo																AS GroupRefNo,
		'BDT'																		AS LoanCurrency,
		PCM.InterestRate															AS InterestRate,
		PCM.ExchangeRate															AS ExchangeRate,
		PCM.MasterDocID																AS PCCondition,
		PCM.DrawdownPercentage														AS PctOfPCDisbursement,
		PCM.PCAmountTK																AS LoanAmount,
		CAST(
			COALESCE(
				NULLIF(PCM.PCAmount, 0),
				CASE
					WHEN ISNULL(PCM.ExchangeRate, 0) > 0 THEN PCM.PCAmountTK / PCM.ExchangeRate
					WHEN @USDRate > 0 THEN PCM.PCAmountTK / @USDRate
					ELSE 0
				END
			) AS DECIMAL(18, 2)
		)																			AS USDEquivalent,
		CAST(
			COALESCE(
				PCM.MATURITY_DATE,
				PCD_ADJ.MaturityDate,
				PCM.ExpiryDate,
				PCM.InterestDueDate,
				LC.MATURITY_DATE,
				LC.LoanExpiry,
				CASE
					WHEN ISNULL(PCM.TenorDays, 0) > 0
						THEN DATEADD(DAY, PCM.TenorDays, ISNULL(PCM.PCDisburseDate, PCM.PCCreationDate))
					WHEN ISNULL(PCD_ADJ.Tenor, 0) > 0
						THEN DATEADD(DAY, PCD_ADJ.Tenor, ISNULL(PCM.PCDisburseDate, PCM.PCCreationDate))
					WHEN TRY_CAST(LC.Tenor AS INT) > 0
						THEN DATEADD(DAY, TRY_CAST(LC.Tenor AS INT), ISNULL(PCM.PCDisburseDate, PCM.PCCreationDate))
					WHEN TRY_CAST(LEFT(LTRIM(PCM.TenorDescription), 3) AS INT) > 0
						THEN DATEADD(DAY, TRY_CAST(LEFT(LTRIM(PCM.TenorDescription), 3) AS INT), ISNULL(PCM.PCDisburseDate, PCM.PCCreationDate))
				END,
				MD.ExpiryDate,
				MD_GRP.MaxLCExpiryDate,
				MD.ShipmentDate,
				MD_GRP.MaxLCShipmentDate,
				DATEADD(DAY, 90, ISNULL(PCM.PCDisburseDate, PCM.PCCreationDate))
			) AS DATE
		)																			AS MaturityDate,
		CASE
			WHEN Calc.AdjustedAmount >= PCM.PCAmountTK THEN CAST(0 AS DECIMAL(18, 2))
			ELSE CAST(PCM.PCAmountTK - Calc.AdjustedAmount AS DECIMAL(18, 2))
		END																			AS LoanOutAmt,
		Calc.AdjustedAmount															AS AdjustedAmount,
		CAST(
			CASE
				WHEN Calc.AdjustedAmount > 0 THEN COALESCE(
					LAIC.AdjustedDate,
					PCD_ADJ.AdjustedDate,
					PCM.ClosedDate,
					PCM.DateUpdated,
					PCM.PCApplyDate
				)
				ELSE NULL
			END AS DATE
		)																			AS AdjustedDate,
		ISNULL(PCM.UpdatedBy, PCM.AddedBy)											AS LastModifiedBy,
		ISNULL(GLC.BankBranchID, PCM.BranchID)										AS BranchID,
		PCM.CustomerID																AS CustomerID
	FROM PCDisbursementMaster PCM WITH(NOLOCK)
		OUTER APPLY (
			SELECT
				MAX(P.MATURITY_DATE)														AS MaturityDate,
				MAX(P.TENOR)																AS Tenor,
				MAX(NULLIF(LTRIM(RTRIM(P.PCNumber)), ''))									AS PCNumber,
				SUM(ISNULL(P.AdjustmentAmount, 0))											AS AdjustmentAmount,
				MAX(CASE
					WHEN ISNULL(P.AdjustmentAmount, 0) > 0
						THEN COALESCE(P.DateUpdated, P.DateAdded, P.BOOK_DATE, P.PCGenerationDate)
				END)																		AS AdjustedDate
			FROM PCDisbursement P WITH(NOLOCK)
			WHERE ISNULL(P.IsDeleted, 0) = 0
			  AND (
				  P.PCDMID = PCM.PCDMID
				  OR (NULLIF(LTRIM(RTRIM(PCM.AdditionalFilter)), '') IS NOT NULL AND P.PCNumber = PCM.AdditionalFilter)
				  OR (NULLIF(LTRIM(RTRIM(PCM.ExternalID)), '') IS NOT NULL AND P.ExternalID = PCM.ExternalID)
			  )
		) PCD_ADJ
		OUTER APPLY (
			SELECT
				SUM(COALESCE(NULLIF(L.AdjustmentAmount, 0), L.FCY_AMOUNT, 0))				AS AdjustmentAmount,
				MAX(COALESCE(L.TRN_DT, L.VALUE_DT, L.OAPDate, L.DateUpdated, L.DateAdded))	AS AdjustedDate
			FROM LoanAdjustmentInvoiceChild L WITH(NOLOCK)
			WHERE ISNULL(L.IsDeleted, 0) = 0
			  AND COALESCE(NULLIF(L.AdjustmentAmount, 0), L.FCY_AMOUNT, 0) > 0
			  AND (
				  (NULLIF(LTRIM(RTRIM(PCM.AdditionalFilter)), '') IS NOT NULL AND (L.OAPNumber = PCM.AdditionalFilter OR L.LoanReferenceNumber = PCM.AdditionalFilter OR L.ExternalID = PCM.AdditionalFilter))
				  OR (NULLIF(LTRIM(RTRIM(PCM.PCDMID)), '') IS NOT NULL AND (L.OAPNumber = PCM.PCDMID OR L.LoanReferenceNumber = PCM.PCDMID OR L.ExternalID = PCM.PCDMID))
				  OR (NULLIF(LTRIM(RTRIM(PCM.ExternalID)), '') IS NOT NULL AND (L.OAPNumber = PCM.ExternalID OR L.LoanReferenceNumber = PCM.ExternalID OR L.ExternalID = PCM.ExternalID))
				  OR (PCD_ADJ.PCNumber IS NOT NULL AND (L.OAPNumber = PCD_ADJ.PCNumber OR L.LoanReferenceNumber = PCD_ADJ.PCNumber))
			  )
		) LAIC
		OUTER APPLY (
			SELECT
				MAX(L.MATURITY_DATE) AS MATURITY_DATE,
				MAX(L.LoanExpiry) AS LoanExpiry,
				MAX(L.Tenor) AS Tenor
			FROM LoanCreation L WITH(NOLOCK)
			WHERE ISNULL(L.IsDeleted, 0) = 0
			  AND (
				  (NULLIF(LTRIM(RTRIM(PCM.AdditionalFilter)), '') IS NOT NULL AND (L.LoanNo = PCM.AdditionalFilter OR L.AdditionalFilter = PCM.AdditionalFilter OR L.ExternalID = PCM.AdditionalFilter OR L.ACCOUNT_NUMBER = PCM.AdditionalFilter))
				  OR (NULLIF(LTRIM(RTRIM(PCM.PCDMID)), '') IS NOT NULL AND (L.LoanNo = PCM.PCDMID OR L.AdditionalFilter = PCM.PCDMID OR L.ExternalID = PCM.PCDMID))
				  OR (NULLIF(LTRIM(RTRIM(PCM.ExternalID)), '') IS NOT NULL AND (L.LoanNo = PCM.ExternalID OR L.ExternalID = PCM.ExternalID OR L.ACCOUNT_NUMBER = PCM.ExternalID))
			  )
		) LC
		CROSS APPLY (
			SELECT
				CAST(
					COALESCE(
						NULLIF(LAIC.AdjustmentAmount, 0),
						NULLIF(PCD_ADJ.AdjustmentAmount, 0),
						CASE
							WHEN PCM.ClosedDate IS NOT NULL
							  OR UPPER(LTRIM(RTRIM(ISNULL(PCM.Status, '')))) IN ('CLOSED', 'ADJUSTED', 'LIQUIDATED', 'SETTLED')
								THEN PCM.PCAmountTK
							WHEN PCM.PRINCIPAL_OS > 0 AND PCM.PRINCIPAL_OS < PCM.PCAmountTK
								THEN PCM.PCAmountTK - PCM.PRINCIPAL_OS
							ELSE 0
						END,
						0
					) AS DECIMAL(18, 2)
				) AS AdjustedAmount
		) Calc
		LEFT JOIN MasterDoc MD WITH(NOLOCK) ON MD.MasterDocID = PCM.MasterDocID AND ISNULL(MD.IsDeleted, 0) = 0
		LEFT JOIN (
			SELECT
				GroupSysID,
				MAX(ExpiryDate) AS MaxLCExpiryDate,
				MAX(ShipmentDate) AS MaxLCShipmentDate
			FROM MasterDoc WITH(NOLOCK)
			WHERE ISNULL(IsDeleted, 0) = 0 AND ISNULL(IsCancelled, 0) = 0
			GROUP BY GroupSysID
		) MD_GRP ON MD_GRP.GroupSysID = PCM.GroupRefID
		LEFT JOIN GroupLC GLC WITH(NOLOCK) ON GLC.GroupSysID = PCM.GroupRefID
		LEFT JOIN SystemManager.dbo.CustomerProfileMaster CPM WITH(NOLOCK) ON CPM.CustomerID = PCM.CustomerID
		LEFT JOIN SystemManager..BankProfileBranch BPB WITH(NOLOCK) ON BPB.BranchID = ISNULL(GLC.BankBranchID, PCM.BranchID)
	WHERE ISNULL(PCM.IsDeleted, 0) = 0
		AND PCM.IsCheck = 1
		AND CAST(ISNULL(PCM.PCDisburseDate, PCM.PCCreationDate) AS DATE) >= @FromDate
		AND CAST(ISNULL(PCM.PCDisburseDate, PCM.PCCreationDate) AS DATE) <= @ToDate
	ORDER BY BPB.BranchName, CPM.CustomerName, ISNULL(PCM.PCDisburseDate, PCM.PCCreationDate), PCM.AdditionalFilter;
END
GO
