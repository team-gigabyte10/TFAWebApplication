USE [EFA]
GO
/****** Object:  StoredProcedure [dbo].[spIDBCRegisterExportOutstandingPBL]    Script Date: 12/09/2026 ******/
SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER PROC [dbo].[spIDBCRegisterExportOutstandingPBL]
	@FromDate DATE,
	@ToDate DATE
AS
	-- EXEC spIDBCRegisterExportOutstandingPBL '2024-08-01', '2025-03-03'
	-- Note: Only @FromDate and @ToDate are SP parameters to match IDBCRegisterExportOutstandingPBL.rdl.
	--       CustomerID and BranchName filters in ReportSuiteField (ReportId = 512) filter the returned dataset.
BEGIN
	SET NOCOUNT ON;

	DECLARE @USDRate DECIMAL(18, 4);
	SELECT TOP 1 @USDRate = ConvertFactor
	FROM SystemManager..CurrencyLatestRate WITH(NOLOCK)
	WHERE RateFor = 'BC SELLING' AND CurrencyCode = 'USD' AND ISNULL(ConvertFactor, 0) > 0;

	IF ISNULL(@USDRate, 0) = 0
		SET @USDRate = 1;

	;WITH BaseBills AS (
		SELECT LEB.*
		FROM LocalExportBillInitiationMaster LEB WITH(NOLOCK)
		WHERE ISNULL(LEB.IsDeleted, 0) = 0
		  AND ISNULL(LEB.IsCancelled, 0) = 0
		  AND NULLIF(LTRIM(RTRIM(LEB.ExportLocalBillNo)), '') IS NOT NULL
		  AND CONVERT(DATE, COALESCE(LEB.BillGenerationDate, LEB.DocReceiveDate, LEB.DateAdded)) BETWEEN @FromDate AND @ToDate
		  AND NOT EXISTS (
			  SELECT 1
			  FROM PRSCreationDistributionDetails PRSD WITH(NOLOCK)
			  WHERE ISNULL(PRSD.IsDeleted, 0) = 0
			    AND PRSD.BillRefNo = LEB.EBIID
		  )
	)
	SELECT
		ISNULL(BPB.BranchName, '') AS BranchName,
		COALESCE(
			NULLIF(LTRIM(RTRIM(CPM.CIF)), ''),
			NULLIF(LTRIM(RTRIM(LEB.CustomerCode)), ''),
			NULLIF(LTRIM(RTRIM(MD.CustomerID)), ''),
			NULLIF(LTRIM(RTRIM(G.CustomerID)), ''),
			NULLIF(LTRIM(RTRIM(CPM.CustomerID)), ''),
			''
		) AS CustomerID,
		ISNULL(CPM.CustomerName, '') AS CustomerName,
		COALESCE(
			NULLIF(LTRIM(RTRIM(cus.DisplayCode)), ''),
			CASE WHEN ISNULL(CPM.IsUsed, 0) = 1 THEN 'EPZ' ELSE 'Non-EPZ' END
		) AS CustomerType,
		COALESCE(
			NULLIF(LTRIM(RTRIM(LEB.ExternalID)), ''),
			NULLIF(LTRIM(RTRIM(LEB.CBSRefNo)), ''),
			NULLIF(LTRIM(RTRIM(LEB.RPA_REFERENCE_NO)), ''),
			NULLIF(LTRIM(RTRIM(LEB.REFERENCE_LC_COLL)), ''),
			NULLIF(LTRIM(RTRIM(LEB.TransferringBankReferenceNumber)), ''),
			NULLIF(LTRIM(RTRIM(MD.ExternalID)), ''),
			NULLIF(LTRIM(RTRIM(MD.TransferringBankReferenceNumber)), ''),
			NULLIF(LTRIM(RTRIM(Advi.ExternalId)), ''),
			NULLIF(LTRIM(RTRIM(Advi.RReference)), ''),
			NULLIF(LTRIM(RTRIM(EBM.OtherMessageID)), ''),
			NULLIF(LTRIM(RTRIM(PUR.LoanNumber)), ''),
			NULLIF(LTRIM(RTRIM(LEB.AdditionalFilter)), ''),
			NULLIF(LTRIM(RTRIM(LEB.ExportLocalBillNo)), ''),
			''
		) AS TransactionRef,
		LTRIM(RTRIM(LEB.ExportLocalBillNo)) AS IDBPIDBCNo,
		LEB.BillGenerationDate AS IssueDate,
		COALESCE(
			NULLIF(LTRIM(RTRIM(Advi.LCSCTypeId)), ''),
			CASE WHEN MD.IsSC = 1 THEN 'SC' ELSE 'LC' END
		) AS LCType,
		ISNULL(LEB.CURRENCY_CODE, '') AS Currency,
		ISNULL(LEB.ExportLocalBillAmount, 0) AS BillAmount,
		ISNULL(CONVERT(VARCHAR(10), LEB.ExptRelsDate, 103), '') AS ExpRelsDate,
		COALESCE(EBM.MaturityDate, LEB.MaturityDate) AS ActualMaturityDate,
		CASE
			WHEN COALESCE(EBM.MaturityDate, LEB.MaturityDate) IS NOT NULL
				THEN DATEDIFF(DAY, COALESCE(EBM.MaturityDate, LEB.MaturityDate), GETDATE())
			ELSE 0
		END AS OverdueDays,
		COALESCE(NULLIF(LTRIM(RTRIM(MD.LCNo)), ''), NULLIF(LTRIM(RTRIM(Advi.LCNumber)), ''), '') AS LCNumber,
		COALESCE(MD.IssueDate, Advi.IssueDate) AS LCDate,
		ISNULL(COALESCE(MD.LCAmount, Advi.LCAmount), 0) AS LCValue,
		ISNULL(BuyerContact.Name, '') AS BuyersName,
		ISNULL(IssuingBankContact.BankName, '') AS IssuingBank,
		ISNULL(IssuingBranchContact.BranchName, '') AS IssuingBranch,
		ISNULL(G.GroupRefNo, '') AS JobNumber,
		COALESCE(
			NULLIF(LTRIM(RTRIM(LEB.DRAWING_TYPE)), ''),
			CASE
				WHEN LEB.IsDrawingBill = 1 THEN 'Drawing'
				WHEN NULLIF(LTRIM(RTRIM(LEB.BillNature)), '') IS NOT NULL THEN LEB.BillNature
				WHEN NULLIF(LTRIM(RTRIM(LEB.ExportLocalBillType)), '') IS NOT NULL THEN LEB.ExportLocalBillType
				ELSE 'Regular'
			END,
			''
		) AS DrawingType,
		ISNULL(CONVERT(VARCHAR(10), COALESCE(EBM.AcceptanceReceivedOnDate, LEB.DateOfBillAccepted, LEB.AcceptanceReceivedOnDate), 103), '') AS BanksAcceptDate,
		COALESCE(
			NULLIF(LTRIM(RTRIM(LEB.TransferringBankReferenceNumber)), ''),
			NULLIF(LTRIM(RTRIM(MD.TransferringBankReferenceNumber)), ''),
			NULLIF(LTRIM(RTRIM(EBM.OtherMessageID)), ''),
			NULLIF(LTRIM(RTRIM(LEB.CBSRefNo)), ''),
			NULLIF(LTRIM(RTRIM(LEB.RPA_REFERENCE_NO)), ''),
			NULLIF(LTRIM(RTRIM(LEB.AdditionalFilter)), ''),
			NULLIF(LTRIM(RTRIM(EBM.AdditionalFilter)), ''),
			''
		) AS BanksAcceptRef,
		CAST(ISNULL(COALESCE(NULLIF(LEB.BILL_OUTS_AMT, 0), LEB.ExportLocalBillAmount), 0) * ISNULL(CLR.ConvertFactor, 1) AS DECIMAL(18, 2)) AS OsAmtInTk,
		COALESCE(
			NULLIF(LTRIM(RTRIM(Advi.RReference)), ''),
			NULLIF(LTRIM(RTRIM(LEB.AdditionalFilter)), ''),
			NULLIF(LTRIM(RTRIM(MD.AdditionalFilter)), ''),
			''
		) AS R06Reference,
		CAST(
			CASE
				WHEN @USDRate > 0
					THEN (ISNULL(LEB.ExportLocalBillAmount, 0) * ISNULL(CLR.ConvertFactor, 1)) / @USDRate
				ELSE 0
			END AS DECIMAL(18, 2)
		) AS EquivalentBillAmountUSD,
		ISNULL(Commo.CommodityName, '') AS CommodityName,
		ISNULL(CONVERT(VARCHAR(10), COALESCE(EBM.AcceptanceReceivedOnDate, LEB.DateOfBillAccepted, LEB.AcceptanceReceivedOnDate), 103), '') AS AcceptanceDate,
		ISNULL(CONVERT(VARCHAR(10), COALESCE(EBM.MaturityDate, LEB.MaturityDate), 103), '') AS MaturityDate,
		ISNULL(MD.LCNo, '') AS MasterLCNo,
		MD.IssueDate AS MasterLCDate,
		ISNULL(MD.LCAmount, 0) AS MasterLCValue,
		COALESCE(
			NULLIF(LTRIM(RTRIM(IssuingBranchContact.AgentName)), ''),
			NULLIF(LTRIM(RTRIM(IssuingBankContact.AgentName)), ''),
			''
		) AS IssuingBankADCode,
		COALESCE(
			NULLIF(LTRIM(RTRIM(LEB.TransferringBankReferenceNumber)), ''),
			NULLIF(LTRIM(RTRIM(EBM.OtherMessageID)), ''),
			NULLIF(LTRIM(RTRIM(LEB.CBSRefNo)), ''),
			NULLIF(LTRIM(RTRIM(LEB.RPA_REFERENCE_NO)), ''),
			''
		) AS BangladeshBankAcceptanceID,
		ISNULL(ten.DisplayCode, '') AS LCTypeSightorDeferred,
		ISNULL(COALESCE(MD.Tenor, Advi.Tenor), 0) AS Tenor,
		ISNULL(REPLACE(CONVERT(VARCHAR(11), COALESCE(LEB.BASE_DATE, Advi.DeliveryDate, EBM.AcceptanceReceivedOnDate, LEB.DateOfBillAccepted, LEB.DocReceiveDate), 106), ' ', '-'), '') AS AcceptanceCalculationBasisDate,
		CASE
			WHEN ISNULL(LEB.IsAgainstCancelledBill, 0) = 1 THEN 'Reversed'
			WHEN ISNULL(LEB.IsCancelled, 0) = 1 THEN 'Cancelled'
			WHEN Advi.LiabilityReversalDate IS NOT NULL THEN 'Reversed'
			WHEN ISNULL(EBM.IsClosedCancelWOLiq, 0) = 1 THEN 'Cancelled Without Liquidation'
			ELSE 'Regular'
		END AS ReversalStatus,
		CASE WHEN PUR.EBIID IS NOT NULL THEN 'Purchased' ELSE '' END AS PurchaseStatus,
		COALESCE(
			NULLIF(LTRIM(RTRIM(PUR.LoanNumber)), ''),
			NULLIF(LTRIM(RTRIM(LEB.ExternalID)), ''),
			NULLIF(LTRIM(RTRIM(LEB.ExportLocalBillNo)), ''),
			''
		) AS LoanIDLDNumber,
		COALESCE(
			NULLIF(LTRIM(RTRIM(LEB.AddedBy)), ''),
			NULLIF(LTRIM(RTRIM(PUR.AddedBy)), ''),
			NULLIF(LTRIM(RTRIM(LEB.MakeBy)), ''),
			NULLIF(LTRIM(RTRIM(EBM.AddedBy)), ''),
			NULLIF(LTRIM(RTRIM(MD.AddedBy)), ''),
			''
		) AS Inputter,
		COALESCE(
			NULLIF(LTRIM(RTRIM(LEB.CheckBy)), ''),
			NULLIF(LTRIM(RTRIM(PUR.CheckBy)), ''),
			NULLIF(LTRIM(RTRIM(EBM.CheckBy)), ''),
			NULLIF(LTRIM(RTRIM(MD.CheckBy)), ''),
			NULLIF(LTRIM(RTRIM(Advi.CheckBy)), ''),
			NULLIF(LTRIM(RTRIM(LEB.ExceptionApprovedBy)), ''),
			NULLIF(LTRIM(RTRIM(LEB.UpdatedBy)), ''),
			''
		) AS Authorizer,
		ISNULL(BPB.BranchID, '') AS BranchID,
		ISNULL(BPB.ADBranchID, '') AS ADBranchID
	FROM BaseBills LEB
	-- 1. MasterDoc (strictly TOP 1, exact MasterDocID match prioritized)
	OUTER APPLY (
		SELECT TOP 1
			M.MasterDocID, M.GroupSysID, M.CustomerID, M.BranchID, M.ADBranchID,
			M.LCNo, M.IssueDate, M.LCAmount, M.IsSC, M.ExternalID,
			M.TransferringBankReferenceNumber, M.AdditionalFilter,
			M.Tenor, M.TenorType, M.AddedBy, M.CheckBy, M.LCReceiveID,
			M.OpeningBankCode, M.OpeningBankBranchID, M.Applicant, M.Commodity
		FROM MasterDoc M WITH(NOLOCK)
		WHERE ISNULL(M.IsDeleted, 0) = 0
		  AND (
			  M.MasterDocID = LEB.MasterDocID
			  OR (NULLIF(LTRIM(RTRIM(LEB.REFERENCE_LC_COLL)), '') IS NOT NULL AND M.LCNo = LEB.REFERENCE_LC_COLL)
			  OR (NULLIF(LTRIM(RTRIM(LEB.ExportLocalBillNo)), '') IS NOT NULL AND M.LCNo = LEB.ExportLocalBillNo)
		  )
		ORDER BY
			CASE
				WHEN M.MasterDocID = LEB.MasterDocID THEN 1
				WHEN M.LCNo = LEB.REFERENCE_LC_COLL THEN 2
				ELSE 3
			END
	) MD
	-- 2. GroupLC
	LEFT JOIN GroupLC G WITH(NOLOCK)
		ON G.GroupSysID = MD.GroupSysID AND ISNULL(G.IsDeleted, 0) = 0
	-- 3. LCAdvisingRegister (strictly TOP 1, exact LCReceiveID match prioritized)
	OUTER APPLY (
		SELECT TOP 1
			A.LCReceiveID, A.LCNumber, A.LCSCTypeId, A.ExternalId, A.RReference,
			A.DeliveryDate, A.LiabilityReversalDate, A.CheckBy, A.CustomerType,
			A.BankID, A.BankBranchID, A.Applicant, A.IssueDate, A.LCAmount, A.Tenor, A.TenorType
		FROM LCAdvisingRegister A WITH(NOLOCK)
		WHERE ISNULL(A.IsDeleted, 0) = 0
		  AND (
			  (NULLIF(LTRIM(RTRIM(MD.LCReceiveID)), '') IS NOT NULL AND A.LCReceiveID = MD.LCReceiveID)
			  OR (NULLIF(LTRIM(RTRIM(MD.LCNo)), '') IS NOT NULL AND A.LCNumber = MD.LCNo)
			  OR (NULLIF(LTRIM(RTRIM(LEB.REFERENCE_LC_COLL)), '') IS NOT NULL AND A.LCNumber = LEB.REFERENCE_LC_COLL)
			  OR (NULLIF(LTRIM(RTRIM(LEB.ExportLocalBillNo)), '') IS NOT NULL AND A.LCNumber = LEB.ExportLocalBillNo)
		  )
		ORDER BY
			CASE
				WHEN A.LCReceiveID = MD.LCReceiveID THEN 1
				WHEN A.LCNumber = MD.LCNo THEN 2
				WHEN A.LCNumber = LEB.REFERENCE_LC_COLL THEN 3
				ELSE 4
			END
	) Advi
	-- 4. ExportBillMonitoring (strictly TOP 1 per bill)
	OUTER APPLY (
		SELECT TOP 1
			E.MaturityDate, E.OtherMessageID, E.AcceptanceReceivedOnDate,
			E.AdditionalFilter, E.IsClosedCancelWOLiq, E.AddedBy, E.CheckBy
		FROM ExportBillMonitoring E WITH(NOLOCK)
		WHERE E.EBIID = LEB.EBIID AND ISNULL(E.IsDeleted, 0) = 0
		ORDER BY E.DateAdded DESC
	) EBM
	-- 5. Unified Branch lookup (strictly TOP 1 — eliminates 5x Cartesian explosion & wrong-branch collisions)
	OUTER APPLY (
		SELECT TOP 1
			B.BranchID,
			B.BranchName,
			B.ADBranchID
		FROM (
			VALUES
				(1, NULLIF(LTRIM(RTRIM(LEB.BranchID)), '')),
				(2, NULLIF(LTRIM(RTRIM(LEB.ADBranchID)), '')),
				(3, NULLIF(LTRIM(RTRIM(MD.BranchID)), '')),
				(4, NULLIF(LTRIM(RTRIM(MD.ADBranchID)), '')),
				(5, NULLIF(LTRIM(RTRIM(G.ADBranchID)), ''))
		) AS Src(Prio, RefBranchID)
		INNER JOIN SystemManager..BankProfileBranch B WITH(NOLOCK)
			ON Src.RefBranchID IS NOT NULL
			AND (
				B.BranchID = Src.RefBranchID
				OR B.BranchID = REPLACE(Src.RefBranchID, 'BPB/22/', 'OBPB/25/')
			)
		ORDER BY
			Src.Prio ASC,
			CASE WHEN B.BranchID = Src.RefBranchID THEN 0 ELSE 1 END ASC
	) BPB
	-- 6. Unified Customer lookup (strictly TOP 1, exact CustomerID prioritized over CIF)
	OUTER APPLY (
		SELECT TOP 1
			C.CustomerID, C.CIF, C.CustomerName, C.IsUsed
		FROM (
			VALUES
				(1, NULLIF(LTRIM(RTRIM(LEB.CustomerCode)), '')),
				(2, NULLIF(LTRIM(RTRIM(MD.CustomerID)), '')),
				(3, NULLIF(LTRIM(RTRIM(G.CustomerID)), ''))
		) AS Src(Prio, RefCust)
		INNER JOIN SystemManager..CustomerProfileMaster C WITH(NOLOCK)
			ON Src.RefCust IS NOT NULL
			AND (C.CustomerID = Src.RefCust OR C.CIF = Src.RefCust)
		ORDER BY
			Src.Prio ASC,
			CASE WHEN C.CustomerID = Src.RefCust THEN 0 ELSE 1 END ASC
	) CPM
	-- 7. Buyer / Applicant lookup (strictly TOP 1)
	OUTER APPLY (
		SELECT TOP 1 C.Name
		FROM (
			VALUES
				(1, NULLIF(LTRIM(RTRIM(MD.Applicant)), '')),
				(2, NULLIF(LTRIM(RTRIM(LEB.ApplicantID)), '')),
				(3, NULLIF(LTRIM(RTRIM(Advi.Applicant)), ''))
		) AS Src(Prio, CodeRef)
		INNER JOIN SystemManager..Contacts C WITH(NOLOCK)
			ON Src.CodeRef IS NOT NULL AND C.Code = Src.CodeRef
		WHERE NULLIF(LTRIM(RTRIM(C.Name)), '') IS NOT NULL
		ORDER BY Src.Prio ASC
	) BuyerContact
	-- 8. Issuing Bank lookup (strictly TOP 1)
	OUTER APPLY (
		SELECT TOP 1
			COALESCE(NULLIF(LTRIM(RTRIM(C.Name)), ''), NULLIF(LTRIM(RTRIM(C.ShortName)), ''), '') AS BankName,
			C.AgentName
		FROM (
			VALUES
				(1, NULLIF(LTRIM(RTRIM(Advi.BankID)), '')),
				(2, NULLIF(LTRIM(RTRIM(MD.OpeningBankCode)), '')),
				(3, NULLIF(LTRIM(RTRIM(LEB.IssueingBankCode)), '')),
				(4, COALESCE(NULLIF(LTRIM(RTRIM(LEB.DocSendToBank)), ''), NULLIF(LTRIM(RTRIM(LEB.DocumentSendingBank)), '')))
		) AS Src(Prio, CodeRef)
		INNER JOIN SystemManager..Contacts C WITH(NOLOCK)
			ON Src.CodeRef IS NOT NULL AND C.Code = Src.CodeRef
		WHERE NULLIF(LTRIM(RTRIM(C.Name)), '') IS NOT NULL
		   OR NULLIF(LTRIM(RTRIM(C.ShortName)), '') IS NOT NULL
		ORDER BY Src.Prio ASC
	) IssuingBankContact
	-- 9. Issuing Branch lookup (strictly TOP 1)
	OUTER APPLY (
		SELECT TOP 1
			COALESCE(NULLIF(LTRIM(RTRIM(C.Name)), ''), NULLIF(LTRIM(RTRIM(C.ShortName)), ''), '') AS BranchName,
			C.AgentName
		FROM (
			VALUES
				(1, NULLIF(LTRIM(RTRIM(Advi.BankBranchID)), '')),
				(2, NULLIF(LTRIM(RTRIM(LEB.DocumentSendingBranch)), '')),
				(3, NULLIF(LTRIM(RTRIM(MD.OpeningBankBranchID)), ''))
		) AS Src(Prio, CodeRef)
		INNER JOIN SystemManager..Contacts C WITH(NOLOCK)
			ON Src.CodeRef IS NOT NULL AND C.Code = Src.CodeRef
		WHERE NULLIF(LTRIM(RTRIM(C.Name)), '') IS NOT NULL
		   OR NULLIF(LTRIM(RTRIM(C.ShortName)), '') IS NOT NULL
		ORDER BY Src.Prio ASC
	) IssuingBranchContact
	-- 10. Currency rate (TOP 1)
	OUTER APPLY (
		SELECT TOP 1 ConvertFactor
		FROM SystemManager..CurrencyLatestRate R WITH(NOLOCK)
		WHERE R.CurrencyCode = LEB.CURRENCY_CODE AND R.RateFor = 'BC SELLING'
	) CLR
	-- 11. LDBC Purchase summary (per bill, only active rows)
	OUTER APPLY (
		SELECT
			P.EBIID,
			STUFF((
				SELECT DISTINCT ', ' + LTRIM(RTRIM(PP.LoanNumber))
				FROM LDBCPurchase PP WITH(NOLOCK)
				WHERE ISNULL(PP.IsDeleted, 0) = 0
				  AND ISNULL(PP.IsCancelled, 0) = 0
				  AND PP.EBIID = P.EBIID
				  AND NULLIF(LTRIM(RTRIM(PP.LoanNumber)), '') IS NOT NULL
				FOR XML PATH(''), TYPE
			).value('.', 'NVARCHAR(MAX)'), 1, 2, '') AS LoanNumber,
			MAX(P.AddedBy) AS AddedBy,
			MAX(P.CheckBy) AS CheckBy
		FROM LDBCPurchase P WITH(NOLOCK)
		WHERE ISNULL(P.IsDeleted, 0) = 0
		  AND ISNULL(P.IsCancelled, 0) = 0
		  AND P.EBIID = LEB.EBIID
		GROUP BY P.EBIID
	) PUR
	LEFT JOIN SystemManager..EntityFixedVariables cus WITH(NOLOCK) ON cus.EntityID = Advi.CustomerType
	LEFT JOIN SystemManager..EntityFixedVariables ten WITH(NOLOCK) ON ten.EntityID = COALESCE(NULLIF(LTRIM(RTRIM(MD.TenorType)), ''), Advi.TenorType)
	LEFT JOIN SystemManager..CommodityMaster Commo WITH(NOLOCK) ON Commo.CommodityMasterID = MD.Commodity
	ORDER BY
		CONVERT(DATE, COALESCE(LEB.BillGenerationDate, LEB.DocReceiveDate, LEB.DateAdded)) DESC,
		LEB.ExportLocalBillNo ASC;
END
GO
