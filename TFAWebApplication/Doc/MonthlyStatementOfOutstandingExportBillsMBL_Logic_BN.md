# Monthly Statement of Outstanding Export Bills (MBL) — সম্পূর্ণ লজিক ও টেকনিক্যাল ডকুমেন্টেশন

## ১. রিপোর্ট পরিচিতি ও ফাইলসমূহ

- **রিপোর্টের নাম:** `MONTHLY STATEMENT OF OUTSTANDING EXPORT BILLS.` (বাংলাদেশ ব্যাংকের মাসিক ফরমেট — *Export from Bangladesh to Foreign*, একক: **Equiv. USD in millions**, বিনিময় হার: **MID RATE**)।
- **Stored Procedure:** [spMonthlyStatementOfOutstandingExportBillsMBL.sql](file:///e:/Dev_Nayem/TFAWebApplication/TFAWebApplication/TFAWebApplication/db/MBL/MBL%20SP/spMonthlyStatementOfOutstandingExportBillsMBL.sql) (`192.168.1.3\MBLTEST`, Database: `EFA`)
- **RDL রিপোর্ট:** [MonthlyStatementOfOutstandingExportBillsMBL.rdl](file:///e:/Dev_Nayem/TFAWebApplication/TFAWebApplication/TFAWebApplication/Reports/MBL%20Reports/MonthlyStatementOfOutstandingExportBillsMBL.rdl)
- **রেফারেন্স এক্সেল:** [MONTHLY STATEMENT OF OUTSTANDING EXPORT BILLS.xlsx](file:///e:/Dev_Nayem/TFAWebApplication/TFAWebApplication/TFAWebApplication/Doc/MONTHLY%20STATEMENT%20OF%20OUTSTANDING%20EXPORT%20BILLS.xlsx)

---

## ২. ডেটা ফ্লো (End-to-End Architecture)

```mermaid
flowchart TD
    PARAM["ইনপুট: @AsOnDate (DATE)"] --> DATES["তারিখ সীমা নির্ধারণ\nMonthStart, MonthEnd, PrevMonthEnd"]
    DATES --> BILLS["ExportBillInitiationMaster\n(সক্রিয় Foreign Export Bills <= MonthEnd)"]
    BILLS --> CLASS["প্রতিটি বিলের শ্রেণিবিন্যাস\n১. Sight বনাম Usance\n২. Collection বনাম Purchase\n৩. BranchID নির্ধারণ"]
    BILLS --> REAL["Realization ও Charges হিসাব\nPRSCreationMaster + OtherCharges\n+ PRSDist ফলব্যাক + ARV/RMT"]
    BILLS --> FX["CurrencyLatestRate (MID RATE)\nEquiv. USD in Millions রূপান্তর"]
    CLASS --> POS["প্রতিটি বিলের অবস্থান (BillPosition CTE)\nOpening, Addition, Realized Net & Charges, Closing, AgeDays"]
    REAL --> POS
    FX --> POS
    POS --> GRP["BranchID অনুযায়ী গ্রুপ (DECIMAL 18,6)\nT1ByBranch (৯টি রো) + T2ByBranch (৮টি রো)"]
    GRP --> EXT["Report Viewer এক্সটার্নাল ফিল্টার\n(ঐচ্ছিক BranchID ফিল্টার)"]
    EXT --> RDL["RDL Tablix1 ও Tablix2\nRowOrder দিয়ে Group + SUM()\nএক পৃষ্ঠার A4 স্টেটমেন্ট"]
```

---

## ৩. তারিখ হিসাব ও মুদ্রা রূপান্তর লজিক

### ৩.১ মাসের সময়সীমা নির্ধারণ
SP-তে শুধুমাত্র **`@AsOnDate DATE`** প্যারামিটার নেওয়া হয়েছে। ইউজার মাসের যেকোনো তারিখ ইনপুট দিলেও SP স্বয়ংক্রিয়ভাবে পুরো মাসের সঠিক সীমা বের করে নেয়:
- **`@ReportMonthEnd`** = `EOMONTH(@AsOnDate)` *(রিপোর্ট মাসের শেষ দিন, যেমন `2025-04-30`)*
- **`@ReportMonthStart`** = `DATEFROMPARTS(YEAR(@AsOnDate), MONTH(@AsOnDate), 1)` *(রিপোর্ট মাসের ১ তারিখ, যেমন `2025-04-01`)*
- **`@PrevMonthEnd`** = `DATEADD(DAY, -1, @ReportMonthStart)` *(পূর্ববর্তী মাসের শেষ দিন, যেমন `2025-03-31`)*

### ৩.২ মুদ্রা রূপান্তর (`MID RATE` → Equiv. USD in Millions)
- `[SystemManager]..CurrencyLatestRate` টেবিল থেকে `RateFor = 'MID RATE'` অনুযায়ী USD এবং সংশ্লিষ্ট বিলের মুদ্রার রেট নেওয়া হয়।
- যদি `MID RATE` পাওয়া না যায়, তাহলে নিরাপদ ফলব্যাক হিসেবে `'TT CLEAN'` → `'BC SELLING'` → `120.00` ব্যবহার করা হয়েছে (যাতে Divide-by-Zero বা `NULL` এরর না হয়)।
- প্রতিটি বিলের অ্যামাউন্টকে **Equiv. USD in Millions**-এ রূপান্তরের সূত্র (`FactorToUSDMillion`):
  - যদি বিলের মুদ্রা `USD` হয়: `1.0 / 1,000,000.0`
  - যদি বিলের মুদ্রা অন্য কোনো মুদ্রা হয় (যেমন EUR, GBP, BDT): `(CurrencyMidRate / @USDMidRate) / 1,000,000.0`

---

## ৪. মূল বিজনেস লজিক ও শ্রেণিবিন্যাস নিয়ম

### ৪.১ কোন বিলগুলো অন্তর্ভুক্ত হবে (Scope)
রিপোর্টের শিরোনাম *"Export from Bangladesh to Foreign"* হওয়ায় শুধুমাত্র `ExportBillInitiationMaster` টেবিলের **Foreign Export Bills** নেওয়া হয়েছে (Local/Deemed Export নয়), যেখানে:
- `IsDeleted = 0` এবং `ISNULL(IsCancelled, 0) = 0`
- `ExportBillNo` খালি নয় এবং `ExportBillAmount > 0`
- বিলের তারিখ `BillDate = COALESCE(BillGenerationDate, DocReceiveDate, DateAdded) <= @ReportMonthEnd`

### ৪.২ Sight বনাম Usance শ্রেণিবিন্যাস (`TenorCat`)
কোনো বিল **`Usance`** হিসেবে গণ্য হবে যদি নিচের যেকোনো একটি শর্ত পূরণ হয়; অন্যথায় সেটি **`Sight`**:
- `TENOR_DAYS > 0` হয়, **অথবা**
- `TenorType` অথবা `EntityFixedVariables.DisplayCode` (`TenorType` / `BillNature` থেকে) এর মধ্যে `'Deferred'` বা `'Usance'` থাকে।

### ৪.৩ Collection বনাম Purchase শ্রেণিবিন্যাস (`IsPurchased`)
`@ReportMonthEnd` তারিখের মধ্যে কোনো বিল **`Purchase` (`1`)** হিসেবে গণ্য হবে যদি নিচের যেকোনো একটি সত্য হয়; বাকি সব বিল **`Collection` (`0`)**:
- `PurchaseDiscountForeignDocumentMaster` / `PurchaseDiscountForeignDocumentChild` টেবিলে বিলের FDBP/Purchase রেকর্ড থাকে (`IsDeleted = 0, IsCancelled = 0`, `LoanNumber` বা `DisbursedAmount > 0`, এবং `LoanStartDate/ApplyDate <= @ReportMonthEnd`)
- `LoanCreation` টেবিলে `LoanAgainst = 'ExportBill'` হিসেবে রেকর্ড থাকে (`IsDeleted = 0`, `LoanCreationDate <= @ReportMonthEnd`)
- `EB.BILL_PUR_AMT > 0` অথবা `EB.ExportBillType LIKE '%PUR%'`

### ৪.৪ Realization ও Other Charges (`Item 3`, `3a`, `3b`) হিসাব
`@ReportMonthEnd` পর্যন্ত রিয়ালাইজেশন চারটি স্তর থেকে একত্রিত করা হয়েছে (ডুপ্লিকেট বাদ দিয়ে):
1. **`PRSCreationInvoiceDetails` + `PRSCreationMaster` + `PRSCreationOtherCharges` (প্রধান উৎস):**
   - রিয়ালাইজেশনের তারিখ: `COALESCE(PM.PRSDate, PID.DateAdded, PM.DateAdded)`
   - **Net Proceeds (`3a`):** `SUM(PID.RealizedAmount)`
   - **Other Charges (`3b`):** `SUM(PID.DeductedAmount)` (শূন্য হলে `PM.ForeignBankCharge + PM.ForeignCommission + PM.ShortAmount + PM.DiscountAmount`) + `SUM(PRSCreationOtherCharges.ChargeAmount)`
2. **`PRSCreationMaster` (দ্বিতীয় ফলব্যাক):**
   - যেসব PRS রেকর্ড `PRSCreationInvoiceDetails`-এ নেই কিন্তু `PM.EBIID` আছে।
3. **`PRSCreationDistributionDetails` (তৃতীয় ফলব্যাক):**
   - `BillRefNo` কে `EBIID`, `ExportBillNo`, বা `ExternalID` দিয়ে ম্যাচ করে, যেখানে উপরের দুটি স্তরে রেকর্ড নেই (`IsDeleted = 0, IsReversedFromCBS = 0`)।
4. **`ExportBillAgainstRMTMaster` (ARV / Advance TT সমন্বয়):**
   - অ্যাডভান্স TT/RMT-এর বিপরীতে সমন্বয়কৃত `RMTAdjustedAmount` (`COALESCE(DocReceiveDate, DateAdded)`) নিট প্রসিডস (`3a`)-এ যোগ করা হয়।

---

## ৫. টেবিল ১ — প্রতিটি আইটেমের সহজ ব্যাখ্যা, উদাহরণ ও যাচাই করার SQL Query

ধরা যাক আমরা **এপ্রিল ২০২৫ (`@AsOnDate = '2025-04-30'`)** মাসের রিপোর্ট বের করছি। সেক্ষেত্রে:
- **আগের মাসের শেষ দিন (`@PrevMonthEnd`):** `2025-03-31`
- **রিপোর্ট মাসের শুরু (`@ReportMonthStart`):** `2025-04-01`
- **রিপোর্ট মাসের শেষ দিন (`@ReportMonthEnd`):** `2025-04-30`

### ৫.১ একটি সহজ উদাহরণে পুরো হিসাব বুঝুন
মনে করুন ব্যাংকের কাছে ৩টি বিদেশি রপ্তানি বিল (Foreign Export Bill) আছে:
- **বিল A (মার্চ মাসে তৈরি, `$100`):** মার্চের মধ্যে `$20` রিয়ালাইজ হয়েছে → মার্চ শেষে বকেয়া (Opening) = **`$80`**। এপ্রিল মাসে আরও `$48` নিট প্রসিডস এসেছে এবং `$2` ফরেন ব্যাংক চার্জ কাটা হয়েছে (মোট এপ্রিল রিয়ালাইজেশন = `$50`)। তাই এপ্রিল শেষে ক্লোজিং বকেয়া = `$80 - $50 = $30`।
- **বিল B (এপ্রিল মাসে নতুন তৈরি, `$60`, Collection):** এটি মার্চ শেষে ছিল না (Opening = `$0`), এপ্রিলের নতুন সংযোজন (Addition) = **`$60`**। এপ্রিলে কোনো টাকা আসেনি → এপ্রিল শেষে ক্লোজিং বকেয়া = **`$60`** (Collection = `4a`)।
- **বিল C (এপ্রিল মাসে নতুন তৈরি, `$40`, Purchase/FDBP):** Opening = `$0`, Addition = **`$40`**। এপ্রিলে টাকা আসেনি → এপ্রিল শেষে ক্লোজিং বকেয়া = **`$40`** (Purchase = `4b`)।

এখন টেবিল ১-এ এই ৩টি বিলের যোগফল দেখুন:
1. **Item 1 (Opening):** `$80` *(৩১ মার্চ পর্যন্ত যে বিলগুলো তৈরি হয়েছিল কিন্তু ৩১ মার্চের মধ্যে পুরো টাকা আসেনি)*
2. **Item 2 (Addition):** `$60 + $40 = $100` *(১ এপ্রিল থেকে ৩০ এপ্রিলের মধ্যে নতুন যে বিলগুলো তৈরি হয়েছে)*
3. **Item 3 (Total Realization):** `$50` *(এপ্রিল মাসে মোট যত টাকা সমন্বয়/রিয়ালাইজ হয়েছে)*
   - **3a (Net Proceeds):** `$48` *(ব্যাংকে নিট যে টাকা জমা হয়েছে)*
   - **3b (Other Charges):** `$2` *(বিদেশি ব্যাংক চার্জ, কমিশন, ব্রোকারেজ ইত্যাদি)*
   - মিল: `3a ($48) + 3b ($2) = Item 3 ($50)` ✅
4. **Item 4 (Closing Outstanding):** `$80 + $100 - $50 = $130` *(৩০ এপ্রিল শেষে মোট বকেয়া)*
   - **4a (Collection বকেয়া):** `$30 (বিল A) + $60 (বিল B) = $90`
   - **4b (Purchase/FDBP বকেয়া):** `$40 (বিল C)`
   - **Total `(a+b)`:** `$90 + $40 = $130` ✅ *(হুবহু Item 4-এর সমান!)*

> **কেন Realization-কে `Available (Opening + Addition)` দিয়ে Cap করা হয়?**
> কখনো কখনো এক্সচেঞ্জ রেট পার্থক্য বা ডুপ্লিকেট এন্ট্রির কারণে কোনো বিলের রিয়ালাইজেশন অ্যামাউন্ট তার মূল বিলের চেয়ে `$0.01` বা সামান্য বেশি হয়ে যেতে পারে। Cap করা থাকলে কোনো বিলের ক্লোজিং বকেয়া কখনো নেগেটিভ (`-`) হয় না এবং **`Item 4 = Item 1 + Item 2 - Item 3`** সমীকরণটি শতভাগ মিলে যায়।

---

### ৫.২ প্রতিটি আইটেমের বিস্তারিত নিয়ম (সহজ টেবিল)

| আইটেম | সহজ বাংলায় অর্থ | কোন ডেটাবেস টেবিল ও শর্ত থেকে আসে |
| :--- | :--- | :--- |
| **1. Opening Outstanding** | আগের মাসের শেষ দিন (`31-Mar`) পর্যন্ত কত টাকার রপ্তানি বিল বকেয়া ছিল | `ExportBillInitiationMaster` থেকে `BillDate <= @PrevMonthEnd` এর বিলগুলো নিয়ে তার থেকে `@PrevMonthEnd` পর্যন্ত হওয়া মোট Realization বাদ দিয়ে যা অবশিষ্ট (`> 0`) থাকে। |
| **2. Collection & Purchase (During Month)** | রিপোর্ট মাসে (`01-Apr` থেকে `30-Apr`) নতুন কত টাকার রপ্তানি বিল লজমেন্ট বা পার্চেজ হয়েছে | `ExportBillInitiationMaster` যেখানে `BillDate BETWEEN @ReportMonthStart AND @ReportMonthEnd` (পুরো `ExportBillAmount`)। |
| **3a. Export Proceeds Realised** | রিপোর্ট মাসে (`01-Apr` থেকে `30-Apr`) নিট কত টাকা প্রসিডস ব্যাংকে এসেছে | `PRSCreationMaster.ProcessReceivedAmount` (ফলব্যাক `PRSCreationDistributionDetails.ProceedsRecvd`) + `ExportBillAgainstRMTMaster.RMTAdjustedAmount` (যেখানে `RealizedDate` রিপোর্ট মাসের মধ্যে)। |
| **3b. Other Charges** | রিপোর্ট মাসে ফরেন ব্যাংক চার্জ, কমিশন, ব্রোকারেজ, শর্ট/ডিসকাউন্ট বাবদ কত টাকা কাটা হয়েছে | `PRSCreationMaster` এর (`ForeignBankCharge + ForeignCommission + ShortAmount + DiscountAmount`) + `PRSCreationOtherCharges.ChargeAmount`। |
| **3. Total Realization** | রিপোর্ট মাসে মোট কত টাকার মূল রপ্তানি বিল সমন্বয় হয়েছে | `3a + 3b` (প্রতিটি বিলে সর্বোচ্চ `Opening + Addition` পর্যন্ত)। |
| **4. Closing Outstanding** | রিপোর্ট মাসের শেষ দিন (`30-Apr`) শেষে মোট কত টাকার বিল এখনো বকেয়া আছে | `Item 1 + Item 2 - Item 3` (প্রতিটি বিলের `Opening + Addition - MonthRealized`)। |
| **4a. Collection Outstanding** | ক্লোজিং বকেয়ার মধ্যে যেসব বিল শুধু কালেকশনে পাঠানো হয়েছে (পার্চেজ হয়নি) | Item 4-এর যে বিলগুলোর `IsPurchased = 0`। |
| **4b. Purchase Outstanding** | ক্লোজিং বকেয়ার মধ্যে যেসব বিল ব্যাংক কিনে (FDBP/Purchase) নিয়েছে কিন্তু এখনো বিদেশ থেকে টাকা আসেনি | Item 4-এর যে বিলগুলোর `IsPurchased = 1` (`PurchaseDiscountForeignDocumentMaster`, `LoanCreation`, বা `BILL_PUR_AMT > 0`)। |
| **Total `(a+b)`** | Collection ও Purchase বকেয়ার যোগফল | `4a + 4b` (সর্বদা `Item 4`-এর সমান)। |

---

### ৫.৩ টেবিল থেকে সরাসরি ডেটা দেখার ও যাচাই করার SQL Queries (SSMS-এ রান করার জন্য)

টিম লিডকে লাইভ ডেটা দেখাতে বা প্রতিটি রো-এর মূল রেকর্ড যাচাই করতে নিচের কুয়েরিগুলো সরাসরি `EFA` ডেটাবেসে (`192.168.1.3\MBLTEST`) রান করা যাবে:

#### Query 1: `MID RATE` যাচাই (Currency Conversion Rate)
```sql
SELECT CurrencyCode, RateFor, ConvertFactor
FROM [SystemManager]..CurrencyLatestRate WITH(NOLOCK)
WHERE ISNULL(IsDeleted, 0) = 0
  AND RateFor IN ('MID RATE', 'TT CLEAN', 'BC SELLING')
ORDER BY CurrencyCode, RateFor;
```

#### Query 2: Item 1 (Opening — আগের মাসের শেষ দিন পর্যন্ত বকেয়া বিলগুলোর তালিকা)
```sql
DECLARE @AsOnDate DATE = '2025-04-30';
DECLARE @ReportMonthStart DATE = DATEFROMPARTS(YEAR(@AsOnDate), MONTH(@AsOnDate), 1);
DECLARE @PrevMonthEnd DATE = DATEADD(DAY, -1, @ReportMonthStart);

SELECT
    EB.EBIID,
    EB.ExportBillNo,
    CONVERT(DATE, COALESCE(EB.BillGenerationDate, EB.DocReceiveDate, EB.DateAdded)) AS BillDate,
    COALESCE(EB.CURRENCY_CODE, EB.BILL_CCY, 'USD') AS CCY,
    CASE WHEN ISNULL(EB.TENOR_DAYS, 0) > 0 OR ISNULL(EB.TenorType, '') LIKE '%Deferred%' THEN 'Usance' ELSE 'Sight' END AS TenorCat,
    EB.ExportBillAmount AS BillAmount,
    ISNULL(PrevReal.TotalRealized, 0) AS RealizedUpToPrevMonth,
    (EB.ExportBillAmount - ISNULL(PrevReal.TotalRealized, 0)) AS OpeningOutstandingOrigCCY
FROM ExportBillInitiationMaster EB WITH(NOLOCK)
LEFT JOIN (
    SELECT EBIID, SUM(Amt) AS TotalRealized
    FROM (
        SELECT PM.EBIID,
               ISNULL(PM.ProcessReceivedAmount, 0) + ISNULL(PM.ForeignBankCharge, 0)
               + ISNULL(PM.ForeignCommission, 0) + ISNULL(PM.ShortAmount, 0) + ISNULL(PM.DiscountAmount, 0) AS Amt
        FROM PRSCreationMaster PM WITH(NOLOCK)
        WHERE ISNULL(PM.IsDeleted, 0) = 0
          AND CONVERT(DATE, COALESCE(PM.PRSDate, PM.DateAdded)) <= @PrevMonthEnd
        UNION ALL
        SELECT EB2.EBIID, ISNULL(ARM.RMTAdjustedAmount, 0) AS Amt
        FROM ExportBillAgainstRMTMaster ARM WITH(NOLOCK)
        INNER JOIN ExportBillInitiationMaster EB2 WITH(NOLOCK) ON EB2.ExportBillNo = ARM.ExportBillNo
        WHERE ISNULL(ARM.IsDeleted, 0) = 0 AND ISNULL(ARM.IsCancelled, 0) = 0
          AND CONVERT(DATE, COALESCE(ARM.DocReceiveDate, ARM.DateAdded)) <= @PrevMonthEnd
    ) X
    GROUP BY EBIID
) PrevReal ON PrevReal.EBIID = EB.EBIID
WHERE ISNULL(EB.IsDeleted, 0) = 0
  AND ISNULL(EB.IsCancelled, 0) = 0
  AND NULLIF(LTRIM(RTRIM(EB.ExportBillNo)), '') IS NOT NULL
  AND CONVERT(DATE, COALESCE(EB.BillGenerationDate, EB.DocReceiveDate, EB.DateAdded)) <= @PrevMonthEnd
  AND (EB.ExportBillAmount - ISNULL(PrevReal.TotalRealized, 0)) > 0
ORDER BY BillDate DESC;
```

#### Query 3: Item 2 (During the Month — রিপোর্ট মাসে নতুন লজমেন্ট/পার্চেজ হওয়া বিলগুলো)
```sql
DECLARE @AsOnDate DATE = '2025-04-30';
DECLARE @ReportMonthStart DATE = DATEFROMPARTS(YEAR(@AsOnDate), MONTH(@AsOnDate), 1);
DECLARE @ReportMonthEnd DATE = EOMONTH(@AsOnDate);

SELECT
    EB.EBIID,
    EB.ExportBillNo,
    CONVERT(DATE, COALESCE(EB.BillGenerationDate, EB.DocReceiveDate, EB.DateAdded)) AS BillDate,
    COALESCE(EB.CURRENCY_CODE, EB.BILL_CCY, 'USD') AS CCY,
    CASE WHEN ISNULL(EB.TENOR_DAYS, 0) > 0 OR ISNULL(EB.TenorType, '') LIKE '%Deferred%' THEN 'Usance' ELSE 'Sight' END AS TenorCat,
    EB.ExportBillAmount,
    EB.BranchID
FROM ExportBillInitiationMaster EB WITH(NOLOCK)
WHERE ISNULL(EB.IsDeleted, 0) = 0
  AND ISNULL(EB.IsCancelled, 0) = 0
  AND NULLIF(LTRIM(RTRIM(EB.ExportBillNo)), '') IS NOT NULL
  AND CONVERT(DATE, COALESCE(EB.BillGenerationDate, EB.DocReceiveDate, EB.DateAdded)) BETWEEN @ReportMonthStart AND @ReportMonthEnd
ORDER BY BillDate ASC;
```

#### Query 4: Item 3, 3a ও 3b (রিপোর্ট মাসে Realized Proceeds ও Other Charges)
```sql
DECLARE @AsOnDate DATE = '2025-04-30';
DECLARE @ReportMonthStart DATE = DATEFROMPARTS(YEAR(@AsOnDate), MONTH(@AsOnDate), 1);
DECLARE @ReportMonthEnd DATE = EOMONTH(@AsOnDate);

-- 4a) PRSCreationInvoiceDetails (প্রধান উৎস) + PRSCreationMaster + PRSCreationOtherCharges থেকে রিয়ালাইজেশন ও চার্জ
SELECT
    PID.PRSSysID,
    PID.EBIID,
    EB.ExportBillNo,
    CONVERT(DATE, COALESCE(NULLIF(CAST(PM.PRSDate AS DATE), '1900-01-01'), CAST(PID.DateAdded AS DATE), CAST(PM.DateAdded AS DATE))) AS RealizedDate,
    SUM(ISNULL(PID.RealizedAmount, 0)) AS Item3a_NetProceeds,
    SUM(ISNULL(PID.DeductedAmount, 0)) + MAX(ISNULL(OC.OtherChargesAmt, 0)) AS Item3b_OtherCharges
FROM PRSCreationInvoiceDetails PID WITH(NOLOCK)
INNER JOIN ExportBillInitiationMaster EB WITH(NOLOCK) ON EB.EBIID = PID.EBIID
LEFT JOIN PRSCreationMaster PM WITH(NOLOCK) ON PM.PRSSysID = PID.PRSSysID AND ISNULL(PM.IsDeleted, 0) = 0
LEFT JOIN (
    SELECT P2.PRSSysID, P2.EBIID, SUM(ISNULL(C.ChargeAmount, 0)) AS OtherChargesAmt
    FROM PRSCreationOtherCharges C WITH(NOLOCK)
    INNER JOIN PRSCreationInvoiceDetails P2 WITH(NOLOCK) ON P2.PRSSysID = C.PRSSysID AND ISNULL(P2.IsDeleted, 0) = 0
    WHERE ISNULL(C.IsDeleted, 0) = 0
    GROUP BY P2.PRSSysID, P2.EBIID
) OC ON OC.PRSSysID = PID.PRSSysID AND OC.EBIID = PID.EBIID
WHERE ISNULL(PID.IsDeleted, 0) = 0
  AND CONVERT(DATE, COALESCE(NULLIF(CAST(PM.PRSDate AS DATE), '1900-01-01'), CAST(PID.DateAdded AS DATE), CAST(PM.DateAdded AS DATE))) BETWEEN @ReportMonthStart AND @ReportMonthEnd
GROUP BY PID.PRSSysID, PID.EBIID, EB.ExportBillNo, CONVERT(DATE, COALESCE(NULLIF(CAST(PM.PRSDate AS DATE), '1900-01-01'), CAST(PID.DateAdded AS DATE), CAST(PM.DateAdded AS DATE)))
ORDER BY RealizedDate ASC;

-- 4b) ExportBillAgainstRMTMaster (ARV) থেকে সমন্বয়
SELECT
    ARM.ExportBillNo,
    CONVERT(DATE, COALESCE(ARM.DocReceiveDate, ARM.DateAdded)) AS RealizedDate,
    ARM.RMTAdjustedAmount AS Item3a_ARVAdjusted
FROM ExportBillAgainstRMTMaster ARM WITH(NOLOCK)
WHERE ISNULL(ARM.IsDeleted, 0) = 0
  AND ISNULL(ARM.IsCancelled, 0) = 0
  AND CONVERT(DATE, COALESCE(ARM.DocReceiveDate, ARM.DateAdded)) BETWEEN @ReportMonthStart AND @ReportMonthEnd;
```

#### Query 5: Item 4a (Collection) বনাম 4b (Purchase / FDBP) যাচাই
```sql
DECLARE @AsOnDate DATE = '2025-04-30';
DECLARE @ReportMonthEnd DATE = EOMONTH(@AsOnDate);

SELECT
    EB.EBIID,
    EB.ExportBillNo,
    EB.ExportBillAmount,
    CASE
        WHEN PDF.EBIID IS NOT NULL OR LN.BillNumber IS NOT NULL OR ISNULL(EB.BILL_PUR_AMT, 0) > 0 OR ISNULL(EB.ExportBillType, '') LIKE '%PUR%'
            THEN '4b - Purchase (FDBP)'
        ELSE '4a - Collection'
    END AS BillCategory,
    PDF.LoanNumber AS FDBP_LoanNo,
    LN.LoanNo AS LoanCreation_No,
    EB.BILL_PUR_AMT
FROM ExportBillInitiationMaster EB WITH(NOLOCK)
LEFT JOIN (
    SELECT COALESCE(P.EBIID, C.EBIID) AS EBIID, MAX(P.LoanNumber) AS LoanNumber
    FROM PurchaseDiscountForeignDocumentMaster P WITH(NOLOCK)
    LEFT JOIN PurchaseDiscountForeignDocumentChild C WITH(NOLOCK) ON C.PDFDMID = P.PDFDMID AND ISNULL(C.IsDeleted, 0) = 0
    WHERE ISNULL(P.IsDeleted, 0) = 0 AND ISNULL(P.IsCancelled, 0) = 0
      AND (P.LoanNumber IS NOT NULL OR ISNULL(P.DisbursedAmount, 0) > 0)
      AND CONVERT(DATE, COALESCE(P.LoanStartDate, P.ApplyDate, P.DateAdded)) <= @ReportMonthEnd
    GROUP BY COALESCE(P.EBIID, C.EBIID)
) PDF ON PDF.EBIID = EB.EBIID
LEFT JOIN (
    SELECT BillNumber, MAX(LoanNo) AS LoanNo
    FROM LoanCreation WITH(NOLOCK)
    WHERE ISNULL(IsDeleted, 0) = 0 AND LoanAgainst = 'ExportBill'
      AND CONVERT(DATE, COALESCE(LoanCreationDate, DateAdded)) <= @ReportMonthEnd
    GROUP BY BillNumber
) LN ON LN.BillNumber = EB.ExportBillNo
WHERE ISNULL(EB.IsDeleted, 0) = 0
  AND ISNULL(EB.IsCancelled, 0) = 0
  AND CONVERT(DATE, COALESCE(EB.BillGenerationDate, EB.DocReceiveDate, EB.DateAdded)) <= @ReportMonthEnd;
```

#### Query 6: পুরো রিপোর্টের চূড়ান্ত আউটপুট একসাথে যাচাই (SP Execution)
```sql
-- পুরো ব্যাংকের মোট (All Branches)
EXEC dbo.spMonthlyStatementOfOutstandingExportBillsMBL '2025-04-30';

-- অথবা রিপোর্টের মতো RowOrder অনুযায়ী যোগফল (যদি একাধিক শাখা থাকে):
-- সরাসরি SP-এর আউটপুট RDL-এ RowOrder দিয়ে SUM হয়ে চূড়ান্ত ১৭টি রো দেখায়।
```

---

## ৬. টেবিল ২ — Monthly Maturity Position (বাংলাদেশ ব্যাংক ১২০ দিনের নিয়ম — Rule A)

ক্লোজিং আউটস্ট্যান্ডিং (`ClosingUSD_M > 0`) থাকা প্রতিটি বিলের বয়স `@ReportMonthEnd` তারিখের সাপেক্ষে হিসাব করা হয়েছে:
- `BaseDateForAging = COALESCE(ShipmentDate, SHIPMENT_DATE, BASE_DATE, BillGenerationDate, DocReceiveDate, DateAdded)`
- `AgeDays = MAX(0, DATEDIFF(DAY, BaseDateForAging, @ReportMonthEnd))`

| ক্রমিক | বিবরণ (Particulars) | বয়স (দিন) | কলাম |
| :---: | :--- | :---: | :--- |
| ১ | 1st month following the month under report | `0 – 30` | **Against Current bills** |
| ২ | 2nd month following the month under report | `31 – 60` | **Against Current bills** |
| ৩ | 3rd month following the month under report | `61 – 90` | **Against Current bills** |
| ৪ | 4th month following the month under report | `91 – 120` | **Against Current bills** |
| ৫ | 5th month following the month under report | `121 – 150` | **Against overdue bills** |
| ৬ | 6th month following the month under report | `151 – 180` | **Against overdue bills** |
| ৭ | After 6th month following the month under report | `> 180` | **Against overdue bills** |
| **মোট** | **Total:** | সকল ক্লোজিং বিল | `Current Total + Overdue Total = টেবিল ১ এর Item 4 Total` |

#### Query 7: টেবিল ২ — প্রতিটি বকেয়া বিলের বয়স (AgeDays) ও বাকেট যাচাই
```sql
DECLARE @AsOnDate DATE = '2025-04-30';
DECLARE @ReportMonthEnd DATE = EOMONTH(@AsOnDate);

SELECT
    EB.ExportBillNo,
    CONVERT(DATE, COALESCE(TRY_CONVERT(DATE, EB.ShipmentDate), TRY_CONVERT(DATE, EB.SHIPMENT_DATE), EB.BASE_DATE, EB.BillGenerationDate, EB.DocReceiveDate, EB.DateAdded)) AS BaseDateForAging,
    DATEDIFF(DAY, CONVERT(DATE, COALESCE(TRY_CONVERT(DATE, EB.ShipmentDate), TRY_CONVERT(DATE, EB.SHIPMENT_DATE), EB.BASE_DATE, EB.BillGenerationDate, EB.DocReceiveDate, EB.DateAdded)), @ReportMonthEnd) AS AgeDays,
    CASE
        WHEN DATEDIFF(DAY, CONVERT(DATE, COALESCE(TRY_CONVERT(DATE, EB.ShipmentDate), TRY_CONVERT(DATE, EB.SHIPMENT_DATE), EB.BASE_DATE, EB.BillGenerationDate, EB.DocReceiveDate, EB.DateAdded)), @ReportMonthEnd) <= 30 THEN '1st month (Current)'
        WHEN DATEDIFF(DAY, CONVERT(DATE, COALESCE(TRY_CONVERT(DATE, EB.ShipmentDate), TRY_CONVERT(DATE, EB.SHIPMENT_DATE), EB.BASE_DATE, EB.BillGenerationDate, EB.DocReceiveDate, EB.DateAdded)), @ReportMonthEnd) <= 60 THEN '2nd month (Current)'
        WHEN DATEDIFF(DAY, CONVERT(DATE, COALESCE(TRY_CONVERT(DATE, EB.ShipmentDate), TRY_CONVERT(DATE, EB.SHIPMENT_DATE), EB.BASE_DATE, EB.BillGenerationDate, EB.DocReceiveDate, EB.DateAdded)), @ReportMonthEnd) <= 90 THEN '3rd month (Current)'
        WHEN DATEDIFF(DAY, CONVERT(DATE, COALESCE(TRY_CONVERT(DATE, EB.ShipmentDate), TRY_CONVERT(DATE, EB.SHIPMENT_DATE), EB.BASE_DATE, EB.BillGenerationDate, EB.DocReceiveDate, EB.DateAdded)), @ReportMonthEnd) <= 120 THEN '4th month (Current)'
        WHEN DATEDIFF(DAY, CONVERT(DATE, COALESCE(TRY_CONVERT(DATE, EB.ShipmentDate), TRY_CONVERT(DATE, EB.SHIPMENT_DATE), EB.BASE_DATE, EB.BillGenerationDate, EB.DocReceiveDate, EB.DateAdded)), @ReportMonthEnd) <= 150 THEN '5th month (Overdue)'
        WHEN DATEDIFF(DAY, CONVERT(DATE, COALESCE(TRY_CONVERT(DATE, EB.ShipmentDate), TRY_CONVERT(DATE, EB.SHIPMENT_DATE), EB.BASE_DATE, EB.BillGenerationDate, EB.DocReceiveDate, EB.DateAdded)), @ReportMonthEnd) <= 180 THEN '6th month (Overdue)'
        ELSE 'After 6th month (Overdue)'
    END AS AgingBucket,
    EB.ExportBillAmount
FROM ExportBillInitiationMaster EB WITH(NOLOCK)
WHERE ISNULL(EB.IsDeleted, 0) = 0
  AND ISNULL(EB.IsCancelled, 0) = 0
  AND NULLIF(LTRIM(RTRIM(EB.ExportBillNo)), '') IS NOT NULL
  AND CONVERT(DATE, COALESCE(EB.BillGenerationDate, EB.DocReceiveDate, EB.DateAdded)) <= @ReportMonthEnd
ORDER BY AgeDays DESC;
```

---

## ৭. SP ও RDL প্যারামিটার ছাড়া এক্সটার্নাল `BranchID` ফিল্টারিং কৌশল

এই রিপোর্টে `@BranchID`-কে SP বা RDL প্যারামিটার হিসেবে না রেখে Report Viewer-এর এক্সটার্নাল ফিল্টার (`ReportSuiteField`) দিয়ে ফিল্টার করার জন্য নিচের আর্কিটেকচার ব্যবহার করা হয়েছে:

1. **Stored Procedure-এ:**
   - শুধুমাত্র **`@AsOnDate DATE`** প্যারামিটার নেওয়া হয়েছে।
   - প্রতিটি বিলের `BranchID` (`COALESCE(EB.BranchID, GL.BankBranchID, GL.ADBranchID, '')`) এবং `BranchName` বের করে **`BranchID` অনুযায়ী গ্রুপ করে** টেবিল-১ (৯টি রো) ও টেবিল-২ (৮টি রো) রিটার্ন করা হয়েছে।
   - রাউন্ডিংয়ের গরমিল এড়াতে শাখাভিত্তিক মানগুলো `DECIMAL(18, 6)` প্রিসিশনে রিটার্ন করা হয়েছে।
2. **RDL রিপোর্টে:**
   - `<ReportParameters>` এবং `<QueryParameters>`-এ শুধুমাত্র **`AsOnDate`** রাখা হয়েছে, আর `DataSet1 -> Fields`-এ `BranchID` ও `BranchName` রাখা হয়েছে।
   - `Tablix1` (`GroupT1Row`) ও `Tablix2` (`GroupT2Row`)-কে `RowOrder` অনুযায়ী গ্রুপ করে `=Sum(Fields!Col1Amount.Value)`, `=Sum(Fields!Col2Amount.Value)`, এবং `=Sum(Fields!TotalAmount.Value)` ব্যবহার করা হয়েছে।
3. **সুবিধা:**
   - **কোনো শাখা সিলেক্ট না করলে:** RDL সব শাখার ডেটা যোগ (`SUM`) করে পুরো ব্যাংকের মোট স্টেটমেন্ট দেখায়।
   - **এক বা একাধিক শাখা এক্সটার্নালি সিলেক্ট করলে:** Report Viewer আগে DataTable-কে `BranchID` দিয়ে ফিল্টার করে এবং RDL শুধুমাত্র নির্বাচিত শাখাগুলোর যোগফল দেখায় — কোনো প্যারামিটার এরর বা `0.01` রাউন্ডিং গরমিল ছাড়াই।

---

## ৮. RDL ডিজাইনের উল্লেখযোগ্য টেকনিক্যাল দিকসমূহ

- **সম্পূর্ণ CTE-ভিত্তিক SP (কোনো `#TempTable` নেই):** ফলে SQL Server Report Builder-এ **Refresh Fields** কোনো এরর ছাড়াই কাজ করে।
- **ডায়নামিক ব্যাংক নাম:** `[SystemManager]..Company` (`DsCompanyInfo`) থেকে স্বয়ংক্রিয়ভাবে ব্যাংকের নাম দেখানো হয়।
- **নিরাপদ PageHeader তারিখ ফর্মুলা:** `DateSerial(Year(Parameters!AsOnDate.Value), Month(Parameters!AsOnDate.Value) + 1, 0)` দিয়ে সরাসরি মাসের শেষ তারিখ দেখানো হয়েছে (যাতে ReportViewer-এ PageHeader-এ Dataset Aggregate এরর না আসে)।
- **RDLC-সম্মত দুই লাইনের হেডার:** `<TablixBody>`-এর ভেতরে অবৈধ `<RowSpan>` ব্যবহার না করে অভ্যন্তরীণ বর্ডার লুকিয়ে (`BottomBorder = None` / `TopBorder = None`) নিখুঁত দুই-রো হেডার তৈরি করা হয়েছে।
- **এক পৃষ্ঠার A4 প্রিন্ট লেআউট:** `8.27in x 11.69in` A4 Portrait পেজে টেবিল-১, টেবিল-২ (`0` মানকে `-` দেখিয়ে `#,0.00;(#,0.00);"-"`), এবং নিচের সিগনেচার ব্লক (`Date`, `Official Seal`, `Stamp Signature of the Authorised Dealer`) এক পৃষ্ঠায় সুন্দরভাবে বসে।

---

## ৯. টিম লিডকে সংক্ষেপে বলার সারসংক্ষেপ (১ মিনিটের ব্যাখ্যা)

> *"আমি `spMonthlyStatementOfOutstandingExportBillsMBL` নামে একটি সম্পূর্ণ CTE-ভিত্তিক Stored Procedure তৈরি করেছি যেখানে শুধুমাত্র `@AsOnDate` ইনপুট নেওয়া হয়। ওই তারিখ থেকে স্বয়ংক্রিয়ভাবে রিপোর্ট মাসের শুরু, শেষ এবং আগের মাসের শেষ দিন বের করে `ExportBillInitiationMaster` থেকে সক্রিয় Foreign Export বিলগুলো নেওয়া হয়েছে এবং `CurrencyLatestRate`-এর `MID RATE` ব্যবহার করে সব অ্যামাউন্টকে Equiv. USD in millions-এ কনভার্ট করা হয়েছে।*
>
> *প্রতিটি বিলকে `TENOR_DAYS`/`TenorType` দিয়ে Sight ও Usance-এ এবং `PurchaseDiscountForeignDocumentMaster`, `LoanCreation` ও `BILL_PUR_AMT` দিয়ে Collection ও Purchase-এ ভাগ করা হয়েছে। রিয়ালাইজেশন ও চার্জ (`3a` ও `3b`) আনা হয়েছে `PRSCreationMaster`, `PRSCreationOtherCharges`, `PRSCreationDistributionDetails` ফলব্যাক এবং `ExportBillAgainstRMTMaster` (ARV) থেকে। প্রতিটি বিলে `Opening + Addition - Realization = Closing` এবং `4a + 4b = 4` নিশ্চিত করা হয়েছে। টেবিল-২ এ ওই একই ক্লোজিং বকেয়া বিলগুলোকে বাংলাদেশ ব্যাংকের ১২০ দিনের নিয়মে (Rule A: ০–১২০ দিন Current এবং ১২০+ দিন Overdue) ৭টি মাসিক বাকেটে ভাগ করা হয়েছে, ফলে টেবিল-২ এর গ্র্যান্ড টোটাল হুবহু টেবিল-১ এর আইটেম ৪-এর সাথে মিলে যায়।*
>
> *আর যেহেতু `BranchID`-কে SP বা RDL প্যারামিটার না করে এক্সটার্নালি ফিল্টার করতে হবে, তাই SP থেকে প্রতিটি `BranchID` অনুযায়ী ৬-দশমিক প্রিসিশনে রো রিটার্ন করা হয়েছে এবং RDL-এর দুটি Tablix-এ `RowOrder` অনুযায়ী গ্রুপ করে `SUM()` করা হয়েছে — এতে শাখা ফিল্টার ছাড়া পুরো ব্যাংকের টোটাল এবং শাখা ফিল্টার দিলে নির্দিষ্ট শাখার সঠিক রিপোর্ট পাওয়া যায়।"*
