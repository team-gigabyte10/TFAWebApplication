USE [EFA]
GO

/****** Object:  StoredProcedure [dbo].[spFDBCorFDBPorExportRegisterMBL]    Script Date: 11/29/2026 ******/
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER PROCEDURE [dbo].[spFDBCorFDBPorExportRegisterMBL]
    @FromDate date, @ToDate date
AS
	-- spFDBCorFDBPorExportRegisterMBL '2024-08-01','2025-10-01'
BEGIN
	SET NOCOUNT ON;

	;WITH PDF_CTE AS (
		SELECT
			COALESCE(P.EBIID, C.EBIID) AS EBIID,
			MAX(P.PDFDMID) AS PDFDMID,
			MAX(P.LoanNumber) AS LoanNumber,
			MAX(P.Account_Number) AS Account_Number,
			SUM(ISNULL(P.DisbursedAmount, 0)) AS DisbursedAmount,
			MAX(COALESCE(P.LoanStartDate, P.ApplyDate, P.DateAdded)) AS LoanStartDate,
			MAX(COALESCE(P.MaturityDate, P.AdjustmentEndDate)) AS MaturityDate,
			MAX(P.ExchangeRate) AS ExchangeRate,
			MAX(P.AdjustmentStartDate) AS AdjustmentStartDate,
			MAX(P.DateUpdated) AS DateUpdated
		FROM PurchaseDiscountForeignDocumentMaster P WITH(NOLOCK)
		LEFT JOIN PurchaseDiscountForeignDocumentChild C WITH(NOLOCK) ON C.PDFDMID = P.PDFDMID AND C.IsDeleted = 0
		WHERE P.IsDeleted = 0 AND P.IsCancelled = 0
		GROUP BY COALESCE(P.EBIID, C.EBIID)
	),
	LC_CTE AS (
		SELECT
			LN.BillNumber,
			MAX(LN.ACCOUNT_NUMBER) AS LoanAccountNo,
			MAX(LN.LoanNo) AS LoanNo,
			SUM(ISNULL(LN.LoanAmount, 0)) AS DisbursedAmount,
			MAX(LN.LoanCreationDate) AS DisbursementDate,
			MAX(ISNULL(LN.LoanExpiry, LN.MATURITY_DATE)) AS ExpiryDate,
			MAX(LN.AdjustedDate) AS AdjustedDate,
			SUM(ISNULL(LN.AdjustmentAmount, 0)) AS AdjustmentAmount
		FROM LoanCreation LN WITH(NOLOCK)
		WHERE LN.IsDeleted = 0 AND LN.LoanAgainst = 'ExportBill'
		GROUP BY LN.BillNumber
	),
	LPay_CTE AS (
		SELECT
			LP.RELATED_ACCOUNT,
			MAX(LP.VALUE_DT) AS ValueDate
		FROM LoanPayment LP WITH(NOLOCK)
		WHERE LP.IsDeleted = 0 AND LP.DRCR_IND = 'C'
		GROUP BY LP.RELATED_ACCOUNT
	),
	PRS_CTE AS (
		SELECT
			D.BillRefNo,
			SUM(CASE WHEN D.AllocationHead LIKE '%PC%' OR D.AllocationHead LIKE '%Packing%' OR D.ProductCode LIKE '%PC%' THEN D.DistributedValue ELSE 0 END) AS PCAdjust,
			MAX(CASE WHEN D.AllocationHead LIKE '%PC%' OR D.AllocationHead LIKE '%Packing%' OR D.ProductCode LIKE '%PC%' THEN D.AC_NO END) AS PCNumber,
			SUM(CASE WHEN (D.AllocationHead LIKE '%Build%Up%' OR D.AllocationHead LIKE '%Reserve%Margin%' OR D.AllocationHead LIKE '%Risk%Margin%' OR D.AllocationHead LIKE '%Margin%') AND D.AllocationHead NOT LIKE '%BBLC%' AND D.AllocationHead NOT LIKE '%ERM%' THEN D.DistributedValue ELSE 0 END) AS FCBuildUp,
			SUM(CASE WHEN (D.AllocationHead LIKE '%Loan%' OR D.AllocationHead LIKE '%Settlement%') AND D.AllocationHead NOT LIKE '%PC%' AND D.AllocationHead NOT LIKE '%Packing%' THEN D.DistributedValue ELSE 0 END) AS OtherLoanSettlementExceptPC,
			SUM(CASE WHEN D.AllocationHead LIKE '%ERM%' OR D.AllocationHead LIKE '%Exchange Rate Margin%' THEN D.DistributedValue ELSE 0 END) AS ERM,
			SUM(CASE WHEN D.AllocationHead LIKE '%CD%' OR D.AllocationHead LIKE '%Party%' OR D.AllocationHead LIKE '%Current%Deposit%' THEN D.DistributedValue ELSE 0 END) AS AmtPaidtoPartyAC,
			SUM(CASE WHEN D.AllocationHead LIKE 'AIT%' OR D.AllocationHead LIKE '%Income%Tax%' OR D.AllocationHead LIKE '%Tax%' OR D.AC_NO = '202090210' THEN D.DistributedValue ELSE 0 END) AS TaxDeducted,
			SUM(CASE WHEN D.AllocationHead LIKE '%RMG%' OR D.AllocationHead LIKE '%Central%Fund%' OR D.AC_NO = '202090563' THEN D.DistributedValue ELSE 0 END) AS CFRMGAmount,
			SUM(CASE WHEN D.AllocationHead LIKE '%Commission%' OR D.AC_NO = '303010243' THEN D.DistributedValue ELSE 0 END) AS CollectionCommission,
			SUM(CASE WHEN D.AllocationHead LIKE '%Postage%' OR D.AllocationHead LIKE '%Courier%' OR D.AC_NO IN ('304010313', '304010323') THEN D.DistributedValue ELSE 0 END) AS CourierCharge,
			SUM(CASE WHEN D.AllocationHead LIKE '%Inspection%' OR D.AC_NO = '304010357' THEN D.DistributedValue ELSE 0 END) AS InspectionFee,
			SUM(CASE WHEN D.AllocationHead LIKE '%EXP%Charge%' OR D.AC_NO = '304010322' THEN D.DistributedValue ELSE 0 END) AS EXPCharges,
			SUM(CASE WHEN D.AllocationHead LIKE '%SWIFT%' OR D.AC_NO = '304010325' OR D.AllocationHead LIKE '%Other%Charge%' THEN D.DistributedValue ELSE 0 END) AS OtherCharges,
			SUM(CASE WHEN D.AllocationHead LIKE 'DFC%' OR D.AllocationHead LIKE '%FC%Held%' THEN D.DistributedValue ELSE 0 END) AS FCHELD,
			MAX(CASE WHEN D.AllocationHead LIKE 'DFC%' OR D.AllocationHead LIKE '%FC%Held%' THEN D.AC_NO END) AS FCHeldACNo,
			SUM(CASE WHEN D.AllocationHead LIKE 'ERQ%' AND D.AllocationHead NOT LIKE '%Excess%' THEN D.DistributedValue ELSE 0 END) AS AmountCreditedtoERQAC,
			SUM(CASE WHEN D.AllocationHead LIKE '%Excess%ERQ%' OR D.AllocationHead LIKE 'ORQ%' THEN D.DistributedValue ELSE 0 END) AS ExcessERQ,
			SUM(ISNULL(D.ProceedsRecvd, 0)) AS ProceedsRecvd,
			MAX(COALESCE(D.TransactionSendingTimeToCBS, D.Date)) AS RealizedDate
		FROM PRSCreationDistributionDetails D WITH(NOLOCK)
		WHERE D.IsDeleted = 0
		GROUP BY D.BillRefNo
	),
	PRSM_CTE AS (
		SELECT
			PM.EBIID,
			SUM(ISNULL(PM.ProcessReceivedAmount, 0)) AS RealizedAmount,
			MAX(PM.PRSDate) AS RealizedDate
		FROM PRSCreationMaster PM WITH(NOLOCK)
		WHERE PM.IsDeleted = 0
		GROUP BY PM.EBIID
	),
	PRSOC_CTE AS (
		SELECT
			PID.EBIID,
			SUM(CASE WHEN OC.ChargeHead LIKE '%Postage%' OR OC.ChargeHead LIKE '%Courier%' OR OC.AccountNo IN ('304010313', '304010323') THEN OC.ChargeAmount ELSE 0 END) AS CourierCharge,
			SUM(CASE WHEN OC.ChargeHead LIKE '%Inspection%' OR OC.AccountNo = '304010357' THEN OC.ChargeAmount ELSE 0 END) AS InspectionFee,
			SUM(CASE WHEN OC.ChargeHead LIKE '%EXP%Charge%' OR OC.AccountNo = '304010322' THEN OC.ChargeAmount ELSE 0 END) AS EXPCharges,
			SUM(CASE WHEN OC.ChargeHead LIKE '%RMG%' OR OC.ChargeHead LIKE '%Central%Fund%' OR OC.AccountNo = '202090563' THEN OC.ChargeAmount ELSE 0 END) AS CFRMGAmount,
			SUM(CASE WHEN OC.ChargeHead LIKE '%Commission%' OR OC.AccountNo = '303010243' THEN OC.ChargeAmount ELSE 0 END) AS CollectionCommission,
			SUM(CASE WHEN OC.ChargeHead LIKE '%SWIFT%' OR OC.AccountNo = '304010325' OR (OC.ChargeHead NOT LIKE '%Postage%' AND OC.ChargeHead NOT LIKE '%Courier%' AND OC.ChargeHead NOT LIKE '%Inspection%' AND OC.ChargeHead NOT LIKE '%EXP%' AND OC.ChargeHead NOT LIKE '%Commission%' AND OC.ChargeHead NOT LIKE '%Central%Fund%') THEN OC.ChargeAmount ELSE 0 END) AS OtherCharges
		FROM PRSCreationOtherCharges OC WITH(NOLOCK)
		INNER JOIN PRSCreationInvoiceDetails PID WITH(NOLOCK) ON PID.PRSSysID = OC.PRSSysID AND PID.IsDeleted = 0
		WHERE OC.IsDeleted = 0
		GROUP BY PID.EBIID
	),
	ARV_CTE AS (
		SELECT
			ARM.ExportBillNo,
			SUM(ISNULL(ARM.RMTAdjustedAmount, 0)) AS RMTAdjustedAmount,
			MAX(COALESCE(ARM.DocReceiveDate, ARM.DateAdded)) AS RealizedDate
		FROM ExportBillAgainstRMTMaster ARM WITH(NOLOCK)
		WHERE ARM.IsDeleted = 0 AND ISNULL(ARM.IsCancelled, 0) = 0
		GROUP BY ARM.ExportBillNo
	),
	PRC_CTE AS (
		SELECT
			PID.ExportBillID,
			MAX(PIM.PRCIssueDate) AS PRCIssueDate
		FROM PRCIssuanceMaster PIM WITH(NOLOCK)
		INNER JOIN PRCIssuanceInvoiceDetails PID WITH(NOLOCK) ON PID.PRCSystemID = PIM.PRCSystemID AND PID.IsDeleted = 0
		WHERE PIM.IsDeleted = 0 AND ISNULL(PIM.IsCancelled, 0) = 0
		GROUP BY PID.ExportBillID
	),
	EBM_CTE AS (
		SELECT
			ebm.EBIID,
			MAX(ebm.MaturityDate) AS MaturityDate,
			MAX(ebm.AcceptanceReceivedOnDate) AS AcceptanceReceivedOnDate,
			MAX(ebm.PaymentMessageReceiveOnDate) AS PaymentMessageReceiveOnDate
		FROM ExportBillMonitoring ebm WITH(NOLOCK)
		WHERE ebm.IsDeleted = 0
		GROUP BY ebm.EBIID
	)
	SELECT
		EB.BillGenerationDate AS BillDate,
		EB.ExportBillNo AS ExportBillNo,
		EB.ExternalID AS ExportBillTFID,
		BP.BranchName AS BranchName,
		COALESCE(tenorType.DisplayCode, billNature.DisplayCode, tenordes.DisplayCode, EB.TenorType, EB.BillNature, '') AS DrawType,
		COALESCE(CP.CIF, CP.CustomerID, EB.CustomerCode, '') AS BeneficiaryID,
		CP.CustomerName AS Drawer,
		App.Name AS Drawee,
		COALESCE(NULLIF(EB.Commodity, ''), NULLIF(MD.Commodity, ''), NULLIF(EB.Product, ''), '') AS ParticularsGoodsSector,
		EB.CURRENCY_CODE AS DrawCurrency,
		EB.ExportBillAmount AS BillAmount,
		EB.ExchangeRate AS ExRate,
		ROUND(ISNULL(EB.ExportBillAmount, 0) * ISNULL(NULLIF(EB.ExchangeRate, 0), ISNULL(CLR.ConvertFactor, 1)), 2) AS AmountTk,
		CASE WHEN PDF.EBIID IS NOT NULL OR LC.BillNumber IS NOT NULL OR ISNULL(EB.BILL_PUR_AMT, 0) > 0 OR EB.ExportBillType LIKE '%PUR%' THEN 'Purchase' ELSE 'Collection' END AS PurchaseCollection,
		COALESCE(NULLIF(PDF.DisbursedAmount, 0), NULLIF(LC.DisbursedAmount, 0), NULLIF(EB.BILL_PUR_AMT, 0), NULL) AS FCNegoAmount,
		COALESCE(NULLIF(PDF.LoanNumber, ''), NULLIF(PDF.Account_Number, ''), NULLIF(LC.LoanAccountNo, ''), NULLIF(LC.LoanNo, ''), '') AS LoanACNo,
		CONVERT(DATE, COALESCE(PDF.LoanStartDate, LC.DisbursementDate, PDF.AdjustmentStartDate)) AS NegoDate,
		CONVERT(DATE, COALESCE(PDF.MaturityDate, LC.ExpiryDate)) AS LoanExpiryDate,
		ROUND(COALESCE(NULLIF(PDF.DisbursedAmount * ISNULL(NULLIF(PDF.ExchangeRate, 0), ISNULL(NULLIF(EB.ExchangeRate, 0), CLR.ConvertFactor)), 0), NULLIF(LC.DisbursedAmount * ISNULL(NULLIF(EB.ExchangeRate, 0), CLR.ConvertFactor), 0), NULLIF(EB.BILL_PUR_LCY, 0)), 2) AS LACAmount,
		ISNULL(PRS.PCAdjust, 0) AS PCAdjust,
		ISNULL(PRS.PCNumber, '') AS PCNumber,
		ISNULL(PRS.FCBuildUp, 0) AS FCBuildUp,
		ISNULL(PRS.OtherLoanSettlementExceptPC, 0) AS OtherLoanSettlementExceptPC,
		ISNULL(PRS.ERM, 0) AS ERM,
		ISNULL(PRS.AmtPaidtoPartyAC, 0) AS AmtPaidtoPartyAC,
		ISNULL(PRS.TaxDeducted, 0) AS TaxDeducted,
		ISNULL(PRS.CFRMGAmount, 0) + ISNULL(PRSOC.CFRMGAmount, 0) AS CFRMGAmount,
		ISNULL(PRS.CollectionCommission, 0) + ISNULL(PRSOC.CollectionCommission, 0) AS CollectionCommission,
		ISNULL(PRS.CourierCharge, 0) + ISNULL(PRSOC.CourierCharge, 0) AS CourierCharge,
		ISNULL(PRS.InspectionFee, 0) + ISNULL(PRSOC.InspectionFee, 0) AS InspectionFee,
		ISNULL(PRS.EXPCharges, 0) + ISNULL(PRSOC.EXPCharges, 0) AS EXPCharges,
		ISNULL(PRS.OtherCharges, 0) + ISNULL(PRSOC.OtherCharges, 0) AS OtherCharges,
		COALESCE(NULLIF(EB.EXP_NO, ''), NULLIF(EB.EXP_TYPE, ''), '') AS EXPNo,
		COALESCE(issueingBank.Name, OpeningBank.Name, DocumentsReceivingBank.Name, '') AS DraweeBank,
		COALESCE(nostro.AccountName, nostro.BankName, nostro.AccountNo, '') AS NOSTROBank,
		EB.TENOR_DAYS AS Tenor,
		CONVERT(DATE, COALESCE(ebm.AcceptanceReceivedOnDate, EB.AcceptanceReceivedOnDate)) AS BillAcceptanceDate,
		CONVERT(DATE, COALESCE(ebm.MaturityDate, EB.MaturityDate)) AS BillMaturityDate,
		ISNULL(PRSM.RealizedAmount, ISNULL(PRS.ProceedsRecvd, 0)) + ISNULL(ARV.RMTAdjustedAmount, 0) AS AmountRealized,
		CONVERT(DATE, COALESCE(PRSM.RealizedDate, PRS.RealizedDate, ARV.RealizedDate, EB.ExptRelsDate)) AS DateofRealization,
		ISNULL(PRS.FCHELD, 0) AS FCHELD,
		ISNULL(PRS.FCHeldACNo, '') AS FCHeldACNo,
		ISNULL(PRS.AmountCreditedtoERQAC, 0) AS AmountCreditedtoERQAC,
		ISNULL(PRS.ExcessERQ, 0) AS ExcessERQ,
		CONVERT(DATE, COALESCE(ebm.PaymentMessageReceiveOnDate, EB.PaymentMessageReceiveOnDate, EB.UBSSyncTime)) AS DateofReportingtoBB,
		CONVERT(DATE, PRC.PRCIssueDate) AS DateofPRCIssued,
		CONVERT(DATE, COALESCE(LPay.ValueDate, LC.AdjustedDate, PDF.AdjustmentStartDate, PDF.DateUpdated)) AS FDBPAdjustedDate,
		CASE 
			WHEN (ISNULL(PRSM.RealizedAmount, ISNULL(PRS.ProceedsRecvd, 0)) + ISNULL(ARV.RMTAdjustedAmount, 0)) >= ISNULL(EB.ExportBillAmount, 0) AND ISNULL(EB.ExportBillAmount, 0) > 0 THEN 0 
			WHEN CONVERT(DATE, COALESCE(ebm.MaturityDate, EB.MaturityDate)) < CONVERT(DATE, GETDATE()) THEN DATEDIFF(DAY, COALESCE(ebm.MaturityDate, EB.MaturityDate), GETDATE()) 
			ELSE 0 
		END AS AginginDays,
		MD.LCNo AS ExportLCNo,
		CASE WHEN MD.IsSC = 0 THEN 'LC' ELSE 'SC' END AS LCSC,
		G.GroupRefNo AS JobNumber
	FROM ExportBillInitiationMaster EB WITH(NOLOCK)
		INNER JOIN MasterDoc MD WITH(NOLOCK) ON MD.MasterDocID = EB.MasterDocID
		LEFT JOIN GroupLC G WITH(NOLOCK) ON G.GroupSysID = MD.GroupSysID
		LEFT JOIN SystemManager..CustomerProfileMaster CP WITH(NOLOCK) ON CP.CustomerID = G.CustomerID
		LEFT JOIN SystemManager..BankProfileBranch BP WITH(NOLOCK) ON BP.BranchID = G.BankBranchID
		LEFT JOIN SystemManager..Contacts App WITH(NOLOCK) ON App.Code = MD.Applicant
		LEFT JOIN PDF_CTE PDF ON PDF.EBIID = EB.EBIID
		LEFT JOIN LC_CTE LC ON LC.BillNumber = EB.ExportBillNo
		LEFT JOIN LPay_CTE LPay ON LPay.RELATED_ACCOUNT = COALESCE(PDF.Account_Number, LC.LoanAccountNo)
		LEFT JOIN PRS_CTE PRS ON PRS.BillRefNo = EB.EBIID OR PRS.BillRefNo = EB.ExportBillNo OR PRS.BillRefNo = EB.ExternalID
		LEFT JOIN PRSM_CTE PRSM ON PRSM.EBIID = EB.EBIID
		LEFT JOIN PRSOC_CTE PRSOC ON PRSOC.EBIID = EB.EBIID
		LEFT JOIN ARV_CTE ARV ON ARV.ExportBillNo = EB.ExportBillNo
		LEFT JOIN PRC_CTE PRC ON PRC.ExportBillID = EB.EBIID OR PRC.ExportBillID = EB.ExportBillNo
		LEFT JOIN EBM_CTE ebm ON ebm.EBIID = EB.EBIID
		LEFT JOIN SystemManager..BankProfileNostroAccounts nostro WITH(NOLOCK) ON nostro.BPNACID = EB.NostroAccount
		LEFT JOIN SystemManager..Contacts DocumentsReceivingBank WITH(NOLOCK) ON DocumentsReceivingBank.Code = EB.DocSendToBank
		LEFT JOIN SystemManager..Contacts issueingBank WITH(NOLOCK) ON issueingBank.Code = EB.IssueingBankCode
		LEFT JOIN SystemManager..Contacts OpeningBank WITH(NOLOCK) ON OpeningBank.Code = MD.OpeningBankCode
		LEFT JOIN SystemManager..EntityFixedVariables tenordes WITH(NOLOCK) ON tenordes.EntityID = EB.TenorDescription
		LEFT JOIN SystemManager..EntityFixedVariables tenorType WITH(NOLOCK) ON tenorType.EntityID = EB.TenorType
		LEFT JOIN SystemManager..EntityFixedVariables billNature WITH(NOLOCK) ON billNature.EntityID = EB.BillNature
		LEFT JOIN SystemManager..CurrencyLatestRate CLR WITH(NOLOCK) ON CLR.CurrencyCode = EB.CURRENCY_CODE AND CLR.RateFor = 'BC SELLING'
    WHERE EB.IsDeleted = 0 AND EB.IsCancelled = 0 AND EB.ExportBillNo IS NOT NULL AND CONVERT(DATE, EB.BillGenerationDate) BETWEEN @FromDate AND @ToDate
    ORDER BY EB.ExportBillNo ASC
END
GO
