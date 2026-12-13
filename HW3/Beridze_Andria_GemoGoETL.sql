/*
   Group members:
      Lizi Makharadze
      Ana Maisuradze
      Andria Beridze
      Luka Akirtava
*/

-- PROJECT 2
-- PROJECT 2, STEP 4: CREATE THE EMPTY WAREHOUSE
USE master;
GO
IF DB_ID('GemoGoDW') IS NOT NULL
BEGIN
    ALTER DATABASE GemoGoDW SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE GemoGoDW;
END;
GO
CREATE DATABASE GemoGoDW;
GO
USE GemoGoDW;
GO
CREATE SCHEMA dim;
GO
CREATE SCHEMA fact;
GO

-- Needed for the filtered indexes when the script is run from sqlcmd
SET QUOTED_IDENTIFIER ON;
GO

-- 4.1 Dimensions

-- dim.Date: one table, six roles (OrderDate; Placed, Accepted, PickedUp,
-- Delivered, Cancelled)
CREATE TABLE dim.[Date] (
    DateKey     INT          NOT NULL,   -- yyyymmdd, -1 and -2 = special rows
    FullDate    DATE         NULL,       -- NULL only in the special rows
    [Year]      SMALLINT     NOT NULL,
    Quarter     TINYINT      NOT NULL,
    [Month]     TINYINT      NOT NULL,
    MonthName   NVARCHAR(20) NOT NULL,
    DayOfWeek   NVARCHAR(20) NOT NULL,
    IsWeekend   BIT          NOT NULL,
    IsHoliday   BIT          NOT NULL,
    HolidayName NVARCHAR(50) NULL,
    CONSTRAINT PK_Date PRIMARY KEY (DateKey),
    CONSTRAINT CK_Date_FullDate CHECK (FullDate IS NOT NULL OR DateKey < 0)
);

-- dim.Customer: type 2 for City, Region, Segment. Name, e-mail and phone
-- are not loaded (personal data).
CREATE TABLE dim.Customer (
    CustomerKey    INT IDENTITY(1,1) NOT NULL,
    CustomerID     INT          NOT NULL,        -- business key
    City           NVARCHAR(50) NOT NULL,        -- type 2
    Region         NVARCHAR(50) NOT NULL,        -- type 2
    Segment        NVARCHAR(10) NOT NULL,        -- type 2
    RegisteredDate DATE         NULL,            -- type 0, NULL only in the -1 row
    ValidFrom      DATE         NOT NULL,
    ValidTo        DATE         NOT NULL DEFAULT '9999-12-31',
    IsCurrent      BIT          NOT NULL DEFAULT 1,
    CONSTRAINT PK_Customer PRIMARY KEY (CustomerKey),
    CONSTRAINT CK_Customer_RegisteredDate CHECK (RegisteredDate IS NOT NULL OR CustomerKey < 0),
    CONSTRAINT CK_Customer_Validity CHECK (ValidTo >= ValidFrom)
);

CREATE UNIQUE INDEX UX_Customer_Current
    ON dim.Customer (CustomerID)
    WHERE IsCurrent = 1;

-- dim.Restaurant: CommissionRate is type 2 (Q5 needs the rate on the
-- order date), the other attributes are type 1.
CREATE TABLE dim.Restaurant (
    RestaurantKey  INT IDENTITY(1,1) NOT NULL,
    RestaurantID   INT           NOT NULL,       -- business key
    RestaurantName NVARCHAR(100) NOT NULL,       -- type 1
    CuisineType    NVARCHAR(30)  NOT NULL,       -- type 1
    City           NVARCHAR(50)  NOT NULL,       -- type 1
    Region         NVARCHAR(50)  NOT NULL,       -- type 1
    CommissionRate DECIMAL(4,3)  NOT NULL,       -- type 2, 0.150 = 15%
    IsActive       BIT           NOT NULL,       -- type 1
    JoinedDate     DATE          NULL,           -- type 0, NULL only in the -1 row
    ValidFrom      DATE          NOT NULL,
    ValidTo        DATE          NOT NULL DEFAULT '9999-12-31',
    IsCurrent      BIT           NOT NULL DEFAULT 1,
    CONSTRAINT PK_Restaurant PRIMARY KEY (RestaurantKey),
    CONSTRAINT CK_Restaurant_JoinedDate CHECK (JoinedDate IS NOT NULL OR RestaurantKey < 0),
    CONSTRAINT CK_Restaurant_Validity CHECK (ValidTo >= ValidFrom)
);

CREATE UNIQUE INDEX UX_Restaurant_Current
    ON dim.Restaurant (RestaurantID)
    WHERE IsCurrent = 1;

-- dim.MenuItem: type 1, no versions. The price paid is in
-- fact.OrderLine.UnitPrice; CurrentPrice is only today's menu price.
CREATE TABLE dim.MenuItem (
    MenuItemKey  INT IDENTITY(1,1) NOT NULL,
    MenuItemID   INT           NOT NULL,         -- business key
    RestaurantID INT           NOT NULL,         -- type 0
    ItemName     NVARCHAR(100) NOT NULL,         -- type 1
    Category     NVARCHAR(30)  NOT NULL,         -- type 1
    CurrentPrice DECIMAL(10,2) NOT NULL,         -- type 1
    IsAvailable  BIT           NOT NULL,         -- type 1
    CONSTRAINT PK_MenuItem PRIMARY KEY (MenuItemKey),
    CONSTRAINT UQ_MenuItem_MenuItemID UNIQUE (MenuItemID)
);

-- dim.Courier: type 2 for VehicleType. Courier name is not loaded.
CREATE TABLE dim.Courier (
    CourierKey  INT IDENTITY(1,1) NOT NULL,
    CourierID   INT          NOT NULL,           -- business key
    VehicleType NVARCHAR(10) NOT NULL,           -- type 2
    City        NVARCHAR(50) NOT NULL,           -- type 1
    HiredDate   DATE         NULL,               -- type 0, NULL only in the -1 and -2 rows
    ValidFrom   DATE         NOT NULL,
    ValidTo     DATE         NOT NULL DEFAULT '9999-12-31',
    IsCurrent   BIT          NOT NULL DEFAULT 1,
    CONSTRAINT PK_Courier PRIMARY KEY (CourierKey),
    CONSTRAINT CK_Courier_HiredDate CHECK (HiredDate IS NOT NULL OR CourierKey < 0),
    CONSTRAINT CK_Courier_Validity CHECK (ValidTo >= ValidFrom)
);

CREATE UNIQUE INDEX UX_Courier_Current
    ON dim.Courier (CourierID)
    WHERE IsCurrent = 1;

-- dim.OrderFlags: junk dimension, one row per combination of the flags.
-- Text instead of BIT so that the -1 row can say 'Unknown'.
CREATE TABLE dim.OrderFlags (
    OrderFlagsKey INT          NOT NULL,         -- 1..8, -1 = Unknown
    PaymentMethod NVARCHAR(10) NOT NULL,         -- Card / Cash
    HasPromo      NVARCHAR(10) NOT NULL,         -- Yes / No
    IsScheduled   NVARCHAR(10) NOT NULL,         -- Yes / No
    CONSTRAINT PK_OrderFlags PRIMARY KEY (OrderFlagsKey),
    CONSTRAINT UQ_OrderFlags_Combination UNIQUE (PaymentMethod, HasPromo, IsScheduled)
);
GO

-- 4.2 Facts

-- fact.OrderLine: transaction fact, one row per menu item on an order
CREATE TABLE fact.OrderLine (
    OrderID        INT           NOT NULL,       -- degenerate
    LineNumber     TINYINT       NOT NULL,       -- degenerate
    OrderDateKey   INT           NOT NULL,       -- date of PlacedAt
    CustomerKey    INT           NOT NULL,       -- version valid on the order date
    RestaurantKey  INT           NOT NULL,       -- version valid on the order date
    MenuItemKey    INT           NOT NULL,
    OrderFlagsKey  INT           NOT NULL,
    Quantity       INT           NOT NULL,       -- additive
    UnitPrice      DECIMAL(10,2) NOT NULL,       -- non-additive, price at the sale
    GrossAmount    DECIMAL(10,2) NOT NULL,       -- additive, Quantity x UnitPrice
    DiscountAmount DECIMAL(10,2) NOT NULL,       -- additive
    NetAmount      DECIMAL(10,2) NOT NULL,       -- additive, GrossAmount - DiscountAmount
    CONSTRAINT PK_OrderLine PRIMARY KEY (OrderID, LineNumber),
    CONSTRAINT FK_OrderLine_OrderDate
        FOREIGN KEY (OrderDateKey) REFERENCES dim.[Date] (DateKey),
    CONSTRAINT FK_OrderLine_Customer
        FOREIGN KEY (CustomerKey) REFERENCES dim.Customer (CustomerKey),
    CONSTRAINT FK_OrderLine_Restaurant
        FOREIGN KEY (RestaurantKey) REFERENCES dim.Restaurant (RestaurantKey),
    CONSTRAINT FK_OrderLine_MenuItem
        FOREIGN KEY (MenuItemKey) REFERENCES dim.MenuItem (MenuItemKey),
    CONSTRAINT FK_OrderLine_OrderFlags
        FOREIGN KEY (OrderFlagsKey) REFERENCES dim.OrderFlags (OrderFlagsKey)
);

-- fact.OrderDelivery: accumulating snapshot, one row per order, updated
-- at every stage. Stage date not reached yet = -1, never possible = -2.
CREATE TABLE fact.OrderDelivery (
    OrderID          INT           NOT NULL,     -- degenerate
    PlacedDateKey    INT           NOT NULL,
    AcceptedDateKey  INT           NOT NULL,
    PickedUpDateKey  INT           NOT NULL,
    DeliveredDateKey INT           NOT NULL,
    CancelledDateKey INT           NOT NULL,
    CustomerKey      INT           NOT NULL,
    RestaurantKey    INT           NOT NULL,
    CourierKey       INT           NOT NULL,     -- -1 = not assigned yet, -2 = never
    OrderFlagsKey    INT           NOT NULL,
    OrderStatus      NVARCHAR(12)  NOT NULL,     -- degenerate
    ItemCount        INT           NOT NULL,     -- additive
    FoodAmount       DECIMAL(10,2) NOT NULL,     -- additive, sum of NetAmount
    DeliveryFee      DECIMAL(10,2) NOT NULL,     -- additive
    TipAmount        DECIMAL(10,2) NOT NULL,     -- additive
    MinutesToAccept  INT           NULL,         -- additive, NULL until accepted
    MinutesToPickUp  INT           NULL,         -- additive, NULL until picked up
    MinutesToDeliver INT           NULL,         -- additive, PlacedAt -> DeliveredAt
    RestaurantStars  INT           NULL,         -- non-additive, NULL = not rated
    CourierStars     INT           NULL,         -- non-additive, NULL = not rated
    CONSTRAINT PK_OrderDelivery PRIMARY KEY (OrderID),
    CONSTRAINT FK_OrderDelivery_PlacedDate
        FOREIGN KEY (PlacedDateKey) REFERENCES dim.[Date] (DateKey),
    CONSTRAINT FK_OrderDelivery_AcceptedDate
        FOREIGN KEY (AcceptedDateKey) REFERENCES dim.[Date] (DateKey),
    CONSTRAINT FK_OrderDelivery_PickedUpDate
        FOREIGN KEY (PickedUpDateKey) REFERENCES dim.[Date] (DateKey),
    CONSTRAINT FK_OrderDelivery_DeliveredDate
        FOREIGN KEY (DeliveredDateKey) REFERENCES dim.[Date] (DateKey),
    CONSTRAINT FK_OrderDelivery_CancelledDate
        FOREIGN KEY (CancelledDateKey) REFERENCES dim.[Date] (DateKey),
    CONSTRAINT FK_OrderDelivery_Customer
        FOREIGN KEY (CustomerKey) REFERENCES dim.Customer (CustomerKey),
    CONSTRAINT FK_OrderDelivery_Restaurant
        FOREIGN KEY (RestaurantKey) REFERENCES dim.Restaurant (RestaurantKey),
    CONSTRAINT FK_OrderDelivery_Courier
        FOREIGN KEY (CourierKey) REFERENCES dim.Courier (CourierKey),
    CONSTRAINT FK_OrderDelivery_OrderFlags
        FOREIGN KEY (OrderFlagsKey) REFERENCES dim.OrderFlags (OrderFlagsKey)
);
GO

-- 4.3 dim.Date: 2025-01-01 to 2027-12-31

-- 1 January 1900 was a Monday, so WeekdayNo 0 = Monday, 5/6 = weekend.
-- Names come from fixed lists, so the result does not depend on the
-- server language or DATEFIRST.
WITH Numbers AS (
    SELECT TOP (1095)
           CAST(ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS INT) AS n
    FROM   sys.all_objects AS a
    CROSS JOIN sys.all_objects AS b
),
DateList AS (
    SELECT d.FullDate,
           DATEDIFF(DAY, '19000101', d.FullDate) % 7 AS WeekdayNo
    FROM  (SELECT DATEADD(DAY, n, CAST('20250101' AS DATE)) AS FullDate
           FROM   Numbers) AS d
)
INSERT INTO dim.[Date] (DateKey, FullDate, [Year], Quarter, [Month], MonthName,
                        DayOfWeek, IsWeekend, IsHoliday, HolidayName)
SELECT YEAR(FullDate) * 10000 + MONTH(FullDate) * 100 + DAY(FullDate),
       FullDate,
       YEAR(FullDate),
       DATEPART(QUARTER, FullDate),
       MONTH(FullDate),
       CHOOSE(MONTH(FullDate), N'January', N'February', N'March', N'April', N'May', N'June',
              N'July', N'August', N'September', N'October', N'November', N'December'),
       CHOOSE(WeekdayNo + 1, N'Monday', N'Tuesday', N'Wednesday', N'Thursday', N'Friday',
              N'Saturday', N'Sunday'),
       CASE WHEN WeekdayNo IN (5, 6) THEN 1 ELSE 0 END,
       0,
       NULL
FROM   DateList;

-- Special rows. -2 is needed for stage dates that can never happen
-- (DeliveredDateKey of cancelled order 5009), so the table has
-- 1095 + 2 = 1097 rows.
INSERT INTO dim.[Date] (DateKey, FullDate, [Year], Quarter, [Month], MonthName,
                        DayOfWeek, IsWeekend, IsHoliday, HolidayName)
VALUES (-1, NULL, 0, 0, 0, N'Unknown', N'Unknown', 0, 0, N'Unknown');
INSERT INTO dim.[Date] (DateKey, FullDate, [Year], Quarter, [Month], MonthName,
                        DayOfWeek, IsWeekend, IsHoliday, HolidayName)
VALUES (-2, NULL, 0, 0, 0, N'N/A', N'N/A', 0, 0, N'N/A');

-- Public holidays of Georgia, 2026
UPDATE d
SET    d.IsHoliday   = 1,
       d.HolidayName = h.HolidayName
FROM   dim.[Date] AS d
JOIN  (VALUES (20260101, N'New Year'),
              (20260102, N'New Year'),
              (20260107, N'Orthodox Christmas'),
              (20260119, N'Epiphany'),
              (20260303, N'Mother''s Day'),
              (20260308, N'International Women''s Day'),
              (20260409, N'National Unity Day'),
              (20260410, N'Good Friday'),
              (20260411, N'Holy Saturday'),
              (20260412, N'Orthodox Easter Sunday'),
              (20260413, N'Easter Monday'),
              (20260509, N'Victory Day'),
              (20260512, N'St Andrew''s Day'),
              (20260517, N'Family Sanctity Day'),
              (20260526, N'Independence Day'),
              (20260828, N'Mariamoba (St Mary''s Day)'),
              (20261014, N'Svetitskhovloba'),
              (20261123, N'Giorgoba (St George''s Day)')
      ) AS h (DateKey, HolidayName)
      ON h.DateKey = d.DateKey;
GO

-- 4.4 dim.OrderFlags: 2 x 2 x 2 = 8 rows + Unknown

-- 1 = Card/No/No, 2 = Card/No/Yes, ... 8 = Cash/Yes/Yes
INSERT INTO dim.OrderFlags (OrderFlagsKey, PaymentMethod, HasPromo, IsScheduled)
SELECT ROW_NUMBER() OVER (ORDER BY p.SortNo, h.SortNo, s.SortNo),
       p.PaymentMethod,
       h.HasPromo,
       s.IsScheduled
FROM       (VALUES (1, N'Card'), (2, N'Cash')) AS p (SortNo, PaymentMethod)
CROSS JOIN (VALUES (1, N'No'),   (2, N'Yes'))  AS h (SortNo, HasPromo)
CROSS JOIN (VALUES (1, N'No'),   (2, N'Yes'))  AS s (SortNo, IsScheduled);

INSERT INTO dim.OrderFlags (OrderFlagsKey, PaymentMethod, HasPromo, IsScheduled)
VALUES (-1, N'Unknown', N'Unknown', N'Unknown');
GO

-- 4.5 Special rows of the IDENTITY dimensions (as in Lab 7)
-- The special rows are written with IDENTITY_INSERT. That does not set the
-- current identity value, because -1 and -2 are below the seed, so the first
-- key generated in Project 3 is the seed itself, 1. No DBCC CHECKIDENT is
-- used: RESEED 0 on a table whose identity has never generated a value makes
-- the first generated key 0, not 1, and the check query of Project 3 counts
-- only the rows with a key greater than 0.

-- dim.Customer: -1 = Unknown
SET IDENTITY_INSERT dim.Customer ON;
INSERT INTO dim.Customer (CustomerKey, CustomerID, City, Region, Segment, RegisteredDate,
                          ValidFrom, ValidTo, IsCurrent)
VALUES (-1, -1, N'Unknown', N'Unknown', N'Unknown', NULL, '1900-01-01', '9999-12-31', 1);
SET IDENTITY_INSERT dim.Customer OFF;

-- dim.Restaurant: -1 = Unknown
SET IDENTITY_INSERT dim.Restaurant ON;
INSERT INTO dim.Restaurant (RestaurantKey, RestaurantID, RestaurantName, CuisineType, City, Region,
                            CommissionRate, IsActive, JoinedDate, ValidFrom, ValidTo, IsCurrent)
VALUES (-1, -1, N'Unknown', N'Unknown', N'Unknown', N'Unknown',
        0, 0, NULL, '1900-01-01', '9999-12-31', 1);
SET IDENTITY_INSERT dim.Restaurant OFF;

-- dim.MenuItem: -1 = Unknown
SET IDENTITY_INSERT dim.MenuItem ON;
INSERT INTO dim.MenuItem (MenuItemKey, MenuItemID, RestaurantID, ItemName, Category,
                          CurrentPrice, IsAvailable)
VALUES (-1, -1, -1, N'Unknown', N'Unknown', 0, 0);
SET IDENTITY_INSERT dim.MenuItem OFF;

-- dim.Courier: -1 = not known yet (order 5030),
--              -2 = there will never be a courier (order 5005)
SET IDENTITY_INSERT dim.Courier ON;
INSERT INTO dim.Courier (CourierKey, CourierID, VehicleType, City, HiredDate,
                         ValidFrom, ValidTo, IsCurrent)
VALUES (-1, -1, N'Unknown', N'Unknown', NULL, '1900-01-01', '9999-12-31', 1);
INSERT INTO dim.Courier (CourierKey, CourierID, VehicleType, City, HiredDate,
                         ValidFrom, ValidTo, IsCurrent)
VALUES (-2, -2, N'N/A', N'N/A', NULL, '1900-01-01', '9999-12-31', 1);
SET IDENTITY_INSERT dim.Courier OFF;
GO

-- No other data: Project 3 loads the rest.

-- PROJECT 2, STEP 5: QUERIES
USE GemoGoDW;
GO

-- Q3. Food sales (after discounts) by customer segment, as it was on the
-- order date.
-- History: AS IT WAS. CustomerKey points to the customer version valid on
-- the order date, so Nino's January order stays Regular after she became
-- VIP in May. Only delivered orders count as sales. FoodAmount is the sum
-- of NetAmount of the order's lines, so fact.OrderDelivery is enough and
-- the two fact tables are not joined.
SELECT   c.Segment,
         COUNT(*)           AS Orders,
         SUM(od.FoodAmount) AS FoodSales
FROM     fact.OrderDelivery AS od
JOIN     dim.Customer       AS c ON c.CustomerKey = od.CustomerKey
WHERE    od.OrderStatus = N'Delivered'
GROUP BY c.Segment
ORDER BY c.Segment;
GO

-- Q4. Average delivery time in minutes (placed -> delivered) by city and
-- courier vehicle type.
-- History: AS IT WAS for VehicleType (CourierKey points to the version
-- valid on the order date, so courier 1's May deliveries stay Bike);
-- City is the courier's city as it is now (type 1).
-- Orders without a delivery time (MinutesToDeliver NULL) are left out.
SELECT   co.City,
         co.VehicleType,
         COUNT(*)                                       AS DeliveredOrders,
         AVG(CAST(od.MinutesToDeliver AS DECIMAL(10,2))) AS AvgMinutesToDeliver
FROM     fact.OrderDelivery AS od
JOIN     dim.Courier        AS co ON co.CourierKey = od.CourierKey
WHERE    od.MinutesToDeliver IS NOT NULL
GROUP BY co.City, co.VehicleType
ORDER BY co.City, co.VehicleType;
GO

-- Q6. Number of orders and delivery fees on weekends, on public holidays
-- and on other days (by the date the order was placed).
-- History: AS IT IS NOW. dim.Date does not change.
-- Each order is counted once: a holiday that falls on a weekend
-- (12 April 2026) counts as a holiday.
SELECT   t.DayType,
         COUNT(*)            AS Orders,
         SUM(od.DeliveryFee) AS DeliveryFees
FROM     fact.OrderDelivery AS od
JOIN     dim.[Date]         AS d ON d.DateKey = od.PlacedDateKey
CROSS APPLY (SELECT CASE WHEN d.IsHoliday = 1 THEN N'Public holiday'
                         WHEN d.IsWeekend = 1 THEN N'Weekend'
                         ELSE N'Other day'
                    END) AS t (DayType)
GROUP BY t.DayType
ORDER BY t.DayType;
GO

-- Q8. Cancelled orders by stage: cancelled before the restaurant accepted,
-- or after.
-- History: AS IT IS NOW. Only the fact row is needed.
-- AcceptedDateKey = -2: the order was never accepted (before acceptance);
-- a real date (> 0): the restaurant had accepted it (after acceptance).
SELECT   t.CancelStage,
         COUNT(*) AS CancelledOrders
FROM     fact.OrderDelivery AS od
CROSS APPLY (SELECT CASE WHEN od.AcceptedDateKey = -2 THEN N'Before acceptance'
                         WHEN od.AcceptedDateKey > 0  THEN N'After acceptance'
                         ELSE N'Unknown'
                    END) AS t (CancelStage)
WHERE    od.OrderStatus = N'Cancelled'
GROUP BY t.CancelStage
ORDER BY t.CancelStage;
GO

-- Q5 (our choice). Commission earned by GemoGo per restaurant per month:
-- food sales x the commission rate valid on the order date.
-- History: AS IT WAS. RestaurantKey points to the restaurant version valid
-- on the order date, so Pizza Roma's orders before 1 July 2026 use 15%
-- and later orders use 18%. Grouping by RestaurantID puts all versions of one
-- restaurant in one row per month. Only delivered orders count. FoodAmount
-- is the sum of NetAmount of the order's lines, so fact.OrderDelivery is
-- enough and the two fact tables are not joined.
SELECT   r.RestaurantID,
         r.RestaurantName,
         d.[Year],
         d.[Month],
         d.MonthName,
         SUM(od.FoodAmount)                                           AS FoodSales,
         CAST(SUM(od.FoodAmount * r.CommissionRate) AS DECIMAL(10,2)) AS Commission
FROM     fact.OrderDelivery AS od
JOIN     dim.Restaurant     AS r ON r.RestaurantKey = od.RestaurantKey
JOIN     dim.[Date]         AS d ON d.DateKey       = od.PlacedDateKey
WHERE    od.OrderStatus = N'Delivered'
GROUP BY r.RestaurantID, r.RestaurantName, d.[Year], d.[Month], d.MonthName
ORDER BY d.[Year], d.[Month], r.RestaurantID;
GO




-- STEP 1
USE GemoGoDW;
GO

-- making stg and etl schemas
IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = 'stg')
    EXEC('CREATE SCHEMA stg');
GO

IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = 'etl')
    EXEC('CREATE SCHEMA etl');
GO

-- making log tables if not exist, keeping old logs
IF OBJECT_ID('etl.LoadLog', 'U') IS NULL
BEGIN
    CREATE TABLE etl.LoadLog (
        LogID        INT IDENTITY(1,1) PRIMARY KEY,
        LoadDate     DATE NOT NULL,
        StepName     NVARCHAR(50) NOT NULL,
        StartedAt    DATETIME2(0) NOT NULL DEFAULT SYSDATETIME(),
        FinishedAt   DATETIME2(0) NULL,
        Status       NVARCHAR(10) NOT NULL,
        RowsRead     INT NULL,
        RowsInserted INT NULL,
        RowsUpdated  INT NULL,
        RowsRejected INT NULL,
        ErrorMessage NVARCHAR(4000) NULL
    );
END;
GO

IF OBJECT_ID('etl.RejectedRows', 'U') IS NULL
BEGIN
    CREATE TABLE etl.RejectedRows (
        RejectID    INT IDENTITY(1,1) PRIMARY KEY,
        LoadDate    DATE NOT NULL,
        SourceTable SYSNAME NOT NULL,
        SourceKey   NVARCHAR(50) NOT NULL,
        Reason      NVARCHAR(200) NOT NULL,
        Action      NVARCHAR(10) NOT NULL
            CHECK (Action IN (N'Rejected', N'Fixed', N'Defaulted', N'Flagged')),
        LoggedAt    DATETIME2(0) NOT NULL DEFAULT SYSDATETIME()
    );
END;
GO

-- droping staging tables for rerun
DROP TABLE IF EXISTS
    stg.Cities, stg.Customers, stg.Restaurants, stg.MenuItems, stg.Couriers,
    stg.Orders, stg.OrderItems, stg.Ratings, stg.ChangeLog;
GO

-- adding no keys, letting bad data come in
CREATE TABLE stg.Cities (
    CityID INT NULL,
    Name NVARCHAR(50) NULL,
    Region NVARCHAR(50) NULL,
    LoadDate DATE NOT NULL
);

CREATE TABLE stg.Customers (
    CustomerID INT NULL,
    FullName NVARCHAR(100) NULL,
    Email NVARCHAR(100) NULL,
    Phone NVARCHAR(30) NULL,
    CityID INT NULL,
    Segment NVARCHAR(10) NULL,
    RegisteredAt DATETIME2(0) NULL,
    LoadDate DATE NOT NULL
);

CREATE TABLE stg.Restaurants (
    RestaurantID INT NULL,
    Name NVARCHAR(100) NULL,
    CuisineType NVARCHAR(30) NULL,
    CityID INT NULL,
    CommissionRate DECIMAL(4,3) NULL,
    JoinedAt DATE NULL,
    IsActive BIT NULL,
    LoadDate DATE NOT NULL
);

CREATE TABLE stg.MenuItems (
    MenuItemID INT NULL,
    RestaurantID INT NULL,
    Name NVARCHAR(100) NULL,
    Category NVARCHAR(30) NULL,
    Price DECIMAL(8,2) NULL,
    IsAvailable BIT NULL,
    LoadDate DATE NOT NULL
);

CREATE TABLE stg.Couriers (
    CourierID INT NULL,
    FullName NVARCHAR(100) NULL,
    VehicleType NVARCHAR(10) NULL,
    CityID INT NULL,
    HiredAt DATE NULL,
    LoadDate DATE NOT NULL
);

CREATE TABLE stg.Orders (
    OrderID INT NULL,
    CustomerID INT NULL,
    RestaurantID INT NULL,
    CourierID INT NULL,
    Status NVARCHAR(12) NULL,
    PlacedAt DATETIME2(0) NULL,
    AcceptedAt DATETIME2(0) NULL,
    PickedUpAt DATETIME2(0) NULL,
    DeliveredAt DATETIME2(0) NULL,
    CancelledAt DATETIME2(0) NULL,
    PaymentMethod NVARCHAR(10) NULL,
    PromoCode NVARCHAR(20) NULL,
    IsScheduled BIT NULL,
    DeliveryFee DECIMAL(6,2) NULL,
    TipAmount DECIMAL(6,2) NULL,
    LoadDate DATE NOT NULL
);

CREATE TABLE stg.OrderItems (
    OrderID INT NULL,
    LineNumber TINYINT NULL,
    MenuItemID INT NULL,
    Quantity INT NULL,
    UnitPrice DECIMAL(8,2) NULL,
    DiscountAmount DECIMAL(8,2) NULL,
    LoadDate DATE NOT NULL
);

CREATE TABLE stg.Ratings (
    OrderID INT NULL,
    RestaurantStars TINYINT NULL,
    CourierStars TINYINT NULL,
    RatedAt DATETIME2(0) NULL,
    LoadDate DATE NOT NULL
);

CREATE TABLE stg.ChangeLog (
    ChangeID INT NULL,
    TableName SYSNAME NULL,
    RecordID NVARCHAR(50) NULL,
    ColumnName SYSNAME NULL,
    OldValue NVARCHAR(100) NULL,
    NewValue NVARCHAR(100) NULL,
    ChangedAt DATETIME2(0) NULL,
    LoadDate DATE NOT NULL
);
GO

CREATE OR ALTER PROCEDURE etl.usp_Extract
    @LoadDate DATE
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @RowsRead INT;
    DECLARE @StartedAt DATETIME2(0);
    DECLARE @ExtractStartedAt DATETIME2(0) = SYSDATETIME();

    BEGIN TRY
        -- loading all or nothing
        BEGIN TRANSACTION;

        -- doing full extract, tables is small
        SET @StartedAt = SYSDATETIME();
        TRUNCATE TABLE stg.Cities;

        INSERT INTO stg.Cities (CityID, Name, Region, LoadDate)
        SELECT CityID, Name, Region, @LoadDate
        FROM GemoGoDB.dbo.Cities;

        SET @RowsRead = @@ROWCOUNT;

        INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, FinishedAt, Status, RowsRead)
        VALUES (@LoadDate, N'Extract.Cities', @StartedAt, SYSDATETIME(), N'Succeeded', @RowsRead);


        SET @StartedAt = SYSDATETIME();
        TRUNCATE TABLE stg.Customers;

        INSERT INTO stg.Customers
            (CustomerID, FullName, Email, Phone, CityID, Segment, RegisteredAt, LoadDate)
        SELECT CustomerID, FullName, Email, Phone, CityID, Segment, RegisteredAt, @LoadDate
        FROM GemoGoDB.dbo.Customers;

        SET @RowsRead = @@ROWCOUNT;

        INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, FinishedAt, Status, RowsRead)
        VALUES (@LoadDate, N'Extract.Customers', @StartedAt, SYSDATETIME(), N'Succeeded', @RowsRead);


        SET @StartedAt = SYSDATETIME();
        TRUNCATE TABLE stg.Restaurants;

        INSERT INTO stg.Restaurants
            (RestaurantID, Name, CuisineType, CityID, CommissionRate, JoinedAt, IsActive, LoadDate)
        SELECT RestaurantID, Name, CuisineType, CityID, CommissionRate, JoinedAt, IsActive, @LoadDate
        FROM GemoGoDB.dbo.Restaurants;

        SET @RowsRead = @@ROWCOUNT;

        INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, FinishedAt, Status, RowsRead)
        VALUES (@LoadDate, N'Extract.Restaurants', @StartedAt, SYSDATETIME(), N'Succeeded', @RowsRead);


        SET @StartedAt = SYSDATETIME();
        TRUNCATE TABLE stg.MenuItems;

        INSERT INTO stg.MenuItems
            (MenuItemID, RestaurantID, Name, Category, Price, IsAvailable, LoadDate)
        SELECT MenuItemID, RestaurantID, Name, Category, Price, IsAvailable, @LoadDate
        FROM GemoGoDB.dbo.MenuItems;

        SET @RowsRead = @@ROWCOUNT;

        INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, FinishedAt, Status, RowsRead)
        VALUES (@LoadDate, N'Extract.MenuItems', @StartedAt, SYSDATETIME(), N'Succeeded', @RowsRead);


        SET @StartedAt = SYSDATETIME();
        TRUNCATE TABLE stg.Couriers;

        INSERT INTO stg.Couriers
            (CourierID, FullName, VehicleType, CityID, HiredAt, LoadDate)
        SELECT CourierID, FullName, VehicleType, CityID, HiredAt, @LoadDate
        FROM GemoGoDB.dbo.Couriers;

        SET @RowsRead = @@ROWCOUNT;

        INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, FinishedAt, Status, RowsRead)
        VALUES (@LoadDate, N'Extract.Couriers', @StartedAt, SYSDATETIME(), N'Succeeded', @RowsRead);


        SET @StartedAt = SYSDATETIME();
        TRUNCATE TABLE stg.Orders;

        INSERT INTO stg.Orders
            (OrderID, CustomerID, RestaurantID, CourierID, Status,
             PlacedAt, AcceptedAt, PickedUpAt, DeliveredAt, CancelledAt,
             PaymentMethod, PromoCode, IsScheduled, DeliveryFee, TipAmount, LoadDate)
        SELECT OrderID, CustomerID, RestaurantID, CourierID, Status,
               PlacedAt, AcceptedAt, PickedUpAt, DeliveredAt, CancelledAt,
               PaymentMethod, PromoCode, IsScheduled, DeliveryFee, TipAmount, @LoadDate
        FROM GemoGoDB.dbo.Orders;

        SET @RowsRead = @@ROWCOUNT;

        INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, FinishedAt, Status, RowsRead)
        VALUES (@LoadDate, N'Extract.Orders', @StartedAt, SYSDATETIME(), N'Succeeded', @RowsRead);


        SET @StartedAt = SYSDATETIME();
        TRUNCATE TABLE stg.OrderItems;

        INSERT INTO stg.OrderItems
            (OrderID, LineNumber, MenuItemID, Quantity, UnitPrice, DiscountAmount, LoadDate)
        SELECT OrderID, LineNumber, MenuItemID, Quantity, UnitPrice, DiscountAmount, @LoadDate
        FROM GemoGoDB.dbo.OrderItems;

        SET @RowsRead = @@ROWCOUNT;

        INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, FinishedAt, Status, RowsRead)
        VALUES (@LoadDate, N'Extract.OrderItems', @StartedAt, SYSDATETIME(), N'Succeeded', @RowsRead);


        SET @StartedAt = SYSDATETIME();
        TRUNCATE TABLE stg.Ratings;

        INSERT INTO stg.Ratings
            (OrderID, RestaurantStars, CourierStars, RatedAt, LoadDate)
        SELECT OrderID, RestaurantStars, CourierStars, RatedAt, @LoadDate
        FROM GemoGoDB.dbo.Ratings;

        SET @RowsRead = @@ROWCOUNT;

        INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, FinishedAt, Status, RowsRead)
        VALUES (@LoadDate, N'Extract.Ratings', @StartedAt, SYSDATETIME(), N'Succeeded', @RowsRead);


        SET @StartedAt = SYSDATETIME();
        TRUNCATE TABLE stg.ChangeLog;

        INSERT INTO stg.ChangeLog
            (ChangeID, TableName, RecordID, ColumnName, OldValue, NewValue, ChangedAt, LoadDate)
        SELECT ChangeID, TableName, RecordID, ColumnName, OldValue, NewValue, ChangedAt, @LoadDate
        FROM GemoGoDB.dbo.ChangeLog;

        SET @RowsRead = @@ROWCOUNT;

        INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, FinishedAt, Status, RowsRead)
        VALUES (@LoadDate, N'Extract.ChangeLog', @StartedAt, SYSDATETIME(), N'Succeeded', @RowsRead);

        COMMIT TRANSACTION;
    END TRY

    BEGIN CATCH
        -- rolling back first, then saving error
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, FinishedAt, Status, ErrorMessage)
        VALUES (@LoadDate, N'Extract', @ExtractStartedAt, SYSDATETIME(), N'Failed', ERROR_MESSAGE());

        THROW;
    END CATCH;
END;
GO


-- STEP 2
USE GemoGoDW;
GO

-- dim.Date and dim.OrderFlags are loaded in project 2, so only 4 procedures here

-- dim.Customer
-- type 2: City, Region, Segment
-- type 0: RegisteredDate
CREATE OR ALTER PROCEDURE etl.usp_LoadDimCustomer
    @LoadDate DATE
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @LogID INT;
    DECLARE @RowsRead INT = 0;
    DECLARE @RowsInserted INT = 0;
    DECLARE @RowsUpdated INT = 0;
    DECLARE @StartedAt DATETIME2(0) = SYSDATETIME();

    -- log row stays even if the load fails and rolls back
    INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, Status)
    VALUES (@LoadDate, N'dim.Customer', @StartedAt, N'Running');

    SET @LogID = SCOPE_IDENTITY();

    BEGIN TRY
        -- loading all or nothing
        BEGIN TRANSACTION;

        -- temp tables dropped first, so the procedure can always rerun
        DROP TABLE IF EXISTS #Timeline;
        DROP TABLE IF EXISTS #Versions;

        IF NOT EXISTS (SELECT 1 FROM dim.Customer WHERE CustomerID = -1 AND IsCurrent = 1 AND ValidFrom = '19000101')
            THROW 50021, 'dim.Customer special row -1 is missing.', 1;

        SELECT @RowsRead = COUNT(*)
        FROM stg.Customers;

        -- new customers start on the registration date
        SELECT c.CustomerID,
               CAST(c.RegisteredAt AS DATE) AS ValidFrom
        INTO #Timeline
        FROM stg.Customers AS c
        WHERE NOT EXISTS (
            SELECT 1 FROM dim.Customer AS d
            WHERE d.CustomerID = c.CustomerID
        );

        -- adding the original version for customers loaded in project 2
        INSERT INTO #Timeline (CustomerID, ValidFrom)
        SELECT c.CustomerID, CAST(c.RegisteredAt AS DATE)
        FROM stg.Customers AS c
        JOIN (
            SELECT CustomerID
            FROM dim.Customer
            GROUP BY CustomerID
            HAVING COUNT(*) = 1
        ) AS existing
          ON existing.CustomerID = c.CustomerID
        WHERE NOT EXISTS (
            SELECT 1 FROM #Timeline AS t
            WHERE t.CustomerID = c.CustomerID
              AND t.ValidFrom = CAST(c.RegisteredAt AS DATE)
        );

        -- adding history for new customers
        INSERT INTO #Timeline (CustomerID, ValidFrom)
        SELECT DISTINCT c.CustomerID, CAST(ch.ChangedAt AS DATE)
        FROM stg.Customers AS c
        JOIN stg.ChangeLog AS ch
          ON ch.TableName = N'Customers'
         AND TRY_CONVERT(INT, ch.RecordID) = c.CustomerID
         AND ch.ColumnName IN (N'CityID', N'Segment')
        WHERE CAST(ch.ChangedAt AS DATE) > CAST(c.RegisteredAt AS DATE)
          AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
          AND NOT EXISTS (
              SELECT 1 FROM dim.Customer AS d
              WHERE d.CustomerID = c.CustomerID
          )
          AND NOT EXISTS (
              SELECT 1 FROM #Timeline AS t
              WHERE t.CustomerID = c.CustomerID
                AND t.ValidFrom = CAST(ch.ChangedAt AS DATE)
          );

        -- adding only new type 2 versions for existing customers
        INSERT INTO #Timeline (CustomerID, ValidFrom)
        SELECT DISTINCT c.CustomerID, CAST(ch.ChangedAt AS DATE)
        FROM stg.Customers AS c
        JOIN dim.Customer AS d
          ON d.CustomerID = c.CustomerID
         AND d.IsCurrent = 1
        JOIN stg.ChangeLog AS ch
          ON ch.TableName = N'Customers'
         AND TRY_CONVERT(INT, ch.RecordID) = c.CustomerID
         AND ch.ColumnName IN (N'CityID', N'Segment')
        WHERE CAST(ch.ChangedAt AS DATE) > d.ValidFrom
          AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
          AND NOT EXISTS (
              SELECT 1 FROM dim.Customer AS existing
              WHERE existing.CustomerID = c.CustomerID
                AND existing.ValidFrom = CAST(ch.ChangedAt AS DATE)
          )
          AND NOT EXISTS (
              SELECT 1 FROM #Timeline AS t
              WHERE t.CustomerID = c.CustomerID
                AND t.ValidFrom = CAST(ch.ChangedAt AS DATE)
          );

        -- if a type 2 value changed without a ChangeLog row, use @LoadDate
        INSERT INTO #Timeline (CustomerID, ValidFrom)
        SELECT c.CustomerID, @LoadDate
        FROM stg.Customers AS c
        JOIN dim.Customer AS d
          ON d.CustomerID = c.CustomerID
         AND d.IsCurrent = 1
        LEFT JOIN stg.Cities AS city
          ON city.CityID = c.CityID
        WHERE (
              (EXISTS (SELECT d.City, d.Region EXCEPT SELECT city.Name, city.Region)
               AND NOT EXISTS (
                   SELECT 1 FROM stg.ChangeLog AS ch
                   WHERE ch.TableName = N'Customers'
                     AND TRY_CONVERT(INT, ch.RecordID) = c.CustomerID
                     AND ch.ColumnName = N'CityID'
                     AND CAST(ch.ChangedAt AS DATE) > d.ValidFrom
                     AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
               ))
           OR (EXISTS (SELECT d.Segment EXCEPT SELECT c.Segment)
               AND NOT EXISTS (
                   SELECT 1 FROM stg.ChangeLog AS ch
                   WHERE ch.TableName = N'Customers'
                     AND TRY_CONVERT(INT, ch.RecordID) = c.CustomerID
                     AND ch.ColumnName = N'Segment'
                     AND CAST(ch.ChangedAt AS DATE) > d.ValidFrom
                     AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
               ))
        )
          AND NOT EXISTS (
              SELECT 1 FROM #Timeline AS t
              WHERE t.CustomerID = c.CustomerID AND t.ValidFrom = @LoadDate
          );

        -- finding the values that were valid on each start date
        SELECT c.CustomerID,
               city.Name AS City,
               city.Region,
               COALESCE(lastSegment.NewValue,
                        firstSegment.OldValue,
                        c.Segment) AS Segment,
               CAST(c.RegisteredAt AS DATE) AS RegisteredDate,
               t.ValidFrom,
               CASE WHEN LEAD(t.ValidFrom) OVER
                         (PARTITION BY c.CustomerID ORDER BY t.ValidFrom) IS NULL
                    THEN CAST('9999-12-31' AS DATE)
                    ELSE DATEADD(DAY, -1,
                         LEAD(t.ValidFrom) OVER
                         (PARTITION BY c.CustomerID ORDER BY t.ValidFrom))
               END AS ValidTo,
               CASE WHEN LEAD(t.ValidFrom) OVER
                         (PARTITION BY c.CustomerID ORDER BY t.ValidFrom) IS NULL
                    THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT) END AS IsCurrent
        INTO #Versions
        FROM stg.Customers AS c
        JOIN #Timeline AS t
          ON t.CustomerID = c.CustomerID

        -- city: last change before the date, else first change after, else current
        OUTER APPLY (
            SELECT COALESCE(
                (SELECT TOP (1) TRY_CONVERT(INT, ch.NewValue)
                 FROM stg.ChangeLog AS ch
                 WHERE ch.TableName = N'Customers'
                   AND TRY_CONVERT(INT, ch.RecordID) = c.CustomerID
                   AND ch.ColumnName = N'CityID'
                   AND CAST(ch.ChangedAt AS DATE) <= t.ValidFrom
                   AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
                 ORDER BY ch.ChangedAt DESC, ch.ChangeID DESC),
                (SELECT TOP (1) TRY_CONVERT(INT, ch.OldValue)
                 FROM stg.ChangeLog AS ch
                 WHERE ch.TableName = N'Customers'
                   AND TRY_CONVERT(INT, ch.RecordID) = c.CustomerID
                   AND ch.ColumnName = N'CityID'
                   AND CAST(ch.ChangedAt AS DATE) > t.ValidFrom
                   AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
                 ORDER BY ch.ChangedAt, ch.ChangeID),
                c.CityID
            ) AS CityID
        ) AS cityValue

        -- city id in ChangeLog is text, so looking up name and region here
        OUTER APPLY (
            SELECT TOP (1) ct.Name, ct.Region
            FROM stg.Cities AS ct
            WHERE ct.CityID = cityValue.CityID
        ) AS city

        -- segment: last change on or before the date
        OUTER APPLY (
            SELECT TOP (1) ch.NewValue
            FROM stg.ChangeLog AS ch
            WHERE ch.TableName = N'Customers'
              AND TRY_CONVERT(INT, ch.RecordID) = c.CustomerID
              AND ch.ColumnName = N'Segment'
              AND CAST(ch.ChangedAt AS DATE) <= t.ValidFrom
              AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
            ORDER BY ch.ChangedAt DESC, ch.ChangeID DESC
        ) AS lastSegment

        -- segment: first change after the date, used when no change before
        OUTER APPLY (
            SELECT TOP (1) ch.OldValue
            FROM stg.ChangeLog AS ch
            WHERE ch.TableName = N'Customers'
              AND TRY_CONVERT(INT, ch.RecordID) = c.CustomerID
              AND ch.ColumnName = N'Segment'
              AND CAST(ch.ChangedAt AS DATE) > t.ValidFrom
              AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
            ORDER BY ch.ChangedAt, ch.ChangeID
        ) AS firstSegment;

        -- correcting the original project 2 versions from ChangeLog
        UPDATE d
        SET d.City = v.City,
            d.Region = v.Region,
            d.Segment = v.Segment,
            d.ValidTo = v.ValidTo,
            d.IsCurrent = v.IsCurrent
        FROM dim.Customer AS d
        JOIN #Versions AS v
          ON v.CustomerID = d.CustomerID
         AND v.ValidFrom = d.ValidFrom
        WHERE EXISTS (
            SELECT d.City, d.Region, d.Segment, d.ValidTo, d.IsCurrent
            EXCEPT
            SELECT v.City, v.Region, v.Segment, v.ValidTo, v.IsCurrent
        );

        SET @RowsUpdated += @@ROWCOUNT;

                -- closing the current version when a newer one exists
        UPDATE d
        SET d.ValidTo = DATEADD(DAY, -1, nextVersion.NextValidFrom),
            d.IsCurrent = 0
        FROM dim.Customer AS d
        CROSS APPLY (
            SELECT MIN(v.ValidFrom) AS NextValidFrom
            FROM #Versions AS v
            WHERE v.CustomerID = d.CustomerID
              AND v.ValidFrom > d.ValidFrom
        ) AS nextVersion
        WHERE d.IsCurrent = 1
          AND nextVersion.NextValidFrom IS NOT NULL;

        SET @RowsUpdated += @@ROWCOUNT;

        -- inserting only versions that are not in the dimension yet
        INSERT INTO dim.Customer
            (CustomerID, City, Region, Segment, RegisteredDate,
             ValidFrom, ValidTo, IsCurrent)
        SELECT v.CustomerID, v.City, v.Region, v.Segment, v.RegisteredDate,
               v.ValidFrom, v.ValidTo, v.IsCurrent
        FROM #Versions AS v
        WHERE NOT EXISTS (
            SELECT 1
            FROM dim.Customer AS d
            WHERE d.CustomerID = v.CustomerID
              AND d.ValidFrom = v.ValidFrom
        );

        SET @RowsInserted = @@ROWCOUNT;

        COMMIT TRANSACTION;

        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Succeeded',
            RowsRead = @RowsRead,
            RowsInserted = @RowsInserted,
            RowsUpdated = @RowsUpdated,
            RowsRejected = 0
        WHERE LogID = @LogID;
    END TRY

    BEGIN CATCH
        -- rolling back first, then saving error
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Failed',
            RowsRead = @RowsRead,
            RowsInserted = @RowsInserted,
            RowsUpdated = @RowsUpdated,
            ErrorMessage = ERROR_MESSAGE()
        WHERE LogID = @LogID;

        THROW;
    END CATCH;
END;
GO


-- dim.Restaurant
-- type 2: CommissionRate
-- type 1: RestaurantName, CuisineType, City, Region, IsActive
-- type 0: JoinedDate
CREATE OR ALTER PROCEDURE etl.usp_LoadDimRestaurant
    @LoadDate DATE
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @LogID INT;
    DECLARE @RowsRead INT = 0;
    DECLARE @RowsInserted INT = 0;
    DECLARE @RowsUpdated INT = 0;
    DECLARE @StartedAt DATETIME2(0) = SYSDATETIME();

    INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, Status)
    VALUES (@LoadDate, N'dim.Restaurant', @StartedAt, N'Running');

    SET @LogID = SCOPE_IDENTITY();

    BEGIN TRY
        -- loading all or nothing
        BEGIN TRANSACTION;

        DROP TABLE IF EXISTS #Timeline;
        DROP TABLE IF EXISTS #Versions;

        IF NOT EXISTS (SELECT 1 FROM dim.Restaurant WHERE RestaurantID = -1 AND IsCurrent = 1 AND ValidFrom = '19000101')
            THROW 50025, 'dim.Restaurant special row -1 is missing.', 1;

        SELECT @RowsRead = COUNT(*)
        FROM stg.Restaurants;

        -- correcting the known CuisineType spelling and logging each fix once per load
        -- case sensitive compare, because the default collation ignores case
        INSERT INTO etl.RejectedRows
            (LoadDate, SourceTable, SourceKey, Reason, Action)
        SELECT @LoadDate,
               N'Restaurants',
               CONVERT(NVARCHAR(50), r.RestaurantID),
               CONCAT(N'CuisineType corrected from "', r.CuisineType,
                      N'" to "', normalized.CuisineType, N'"'),
               N'Fixed'
        FROM stg.Restaurants AS r
        CROSS APPLY (
            SELECT CASE
                     WHEN LOWER(LTRIM(RTRIM(r.CuisineType))) = N'georgian'
                     THEN N'Georgian'
                     ELSE r.CuisineType
                   END AS CuisineType
        ) AS normalized
        WHERE r.CuisineType IS NOT NULL
          AND r.CuisineType COLLATE Latin1_General_CS_AS
              <> normalized.CuisineType COLLATE Latin1_General_CS_AS
          AND NOT EXISTS (
              SELECT 1
              FROM etl.RejectedRows AS rr
              WHERE rr.LoadDate = @LoadDate
                AND rr.SourceTable = N'Restaurants'
                AND rr.SourceKey = CONVERT(NVARCHAR(50), r.RestaurantID)
                AND rr.Action = N'Fixed'
                AND rr.Reason COLLATE Latin1_General_CS_AS
                    = CONCAT(N'CuisineType corrected from "', r.CuisineType,
                             N'" to "', normalized.CuisineType, N'"')
                      COLLATE Latin1_General_CS_AS
          );

        -- type 1: overwriting changed values on all versions of the restaurant
        UPDATE d
        SET d.RestaurantName = r.Name,
            d.CuisineType = normalized.CuisineType,
            d.City = c.Name,
            d.Region = c.Region,
            d.IsActive = r.IsActive
        FROM dim.Restaurant AS d
        JOIN stg.Restaurants AS r
          ON r.RestaurantID = d.RestaurantID
        LEFT JOIN stg.Cities AS c
          ON c.CityID = r.CityID
        CROSS APPLY (
            SELECT CASE
                     WHEN LOWER(LTRIM(RTRIM(r.CuisineType))) = N'georgian'
                     THEN N'Georgian'
                     ELSE r.CuisineType
                   END AS CuisineType
        ) AS normalized
        WHERE EXISTS (
            SELECT d.RestaurantName,
                   d.CuisineType COLLATE Latin1_General_CS_AS,
                   d.City, d.Region, d.IsActive
            EXCEPT
            SELECT r.Name,
                   normalized.CuisineType COLLATE Latin1_General_CS_AS,
                   c.Name, c.Region, r.IsActive
        );

        SET @RowsUpdated += @@ROWCOUNT;

        -- new restaurants start on the joined date
        SELECT r.RestaurantID,
               CAST(r.JoinedAt AS DATE) AS ValidFrom
        INTO #Timeline
        FROM stg.Restaurants AS r
        WHERE NOT EXISTS (
            SELECT 1 FROM dim.Restaurant AS d
            WHERE d.RestaurantID = r.RestaurantID
        );

        -- adding the original version for restaurants loaded in project 2
        INSERT INTO #Timeline (RestaurantID, ValidFrom)
        SELECT r.RestaurantID, CAST(r.JoinedAt AS DATE)
        FROM stg.Restaurants AS r
        JOIN (
            SELECT RestaurantID
            FROM dim.Restaurant
            GROUP BY RestaurantID
            HAVING COUNT(*) = 1
        ) AS existing
          ON existing.RestaurantID = r.RestaurantID
        WHERE NOT EXISTS (
            SELECT 1 FROM #Timeline AS t
            WHERE t.RestaurantID = r.RestaurantID
              AND t.ValidFrom = CAST(r.JoinedAt AS DATE)
        );

        -- adding history for new restaurants
        INSERT INTO #Timeline (RestaurantID, ValidFrom)
        SELECT DISTINCT r.RestaurantID, CAST(ch.ChangedAt AS DATE)
        FROM stg.Restaurants AS r
        JOIN stg.ChangeLog AS ch
          ON ch.TableName = N'Restaurants'
         AND TRY_CONVERT(INT, ch.RecordID) = r.RestaurantID
         AND ch.ColumnName = N'CommissionRate'
        WHERE CAST(ch.ChangedAt AS DATE) > CAST(r.JoinedAt AS DATE)
          AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
          AND NOT EXISTS (
              SELECT 1 FROM dim.Restaurant AS d
              WHERE d.RestaurantID = r.RestaurantID
          )
          AND NOT EXISTS (
              SELECT 1 FROM #Timeline AS t
              WHERE t.RestaurantID = r.RestaurantID
                AND t.ValidFrom = CAST(ch.ChangedAt AS DATE)
          );

        -- adding only new type 2 versions for existing restaurants
        INSERT INTO #Timeline (RestaurantID, ValidFrom)
        SELECT DISTINCT r.RestaurantID, CAST(ch.ChangedAt AS DATE)
        FROM stg.Restaurants AS r
        JOIN dim.Restaurant AS d
          ON d.RestaurantID = r.RestaurantID
         AND d.IsCurrent = 1
        JOIN stg.ChangeLog AS ch
          ON ch.TableName = N'Restaurants'
         AND TRY_CONVERT(INT, ch.RecordID) = r.RestaurantID
         AND ch.ColumnName = N'CommissionRate'
        WHERE CAST(ch.ChangedAt AS DATE) > d.ValidFrom
          AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
          AND NOT EXISTS (
              SELECT 1 FROM dim.Restaurant AS existing
              WHERE existing.RestaurantID = r.RestaurantID
                AND existing.ValidFrom = CAST(ch.ChangedAt AS DATE)
          )
          AND NOT EXISTS (
              SELECT 1 FROM #Timeline AS t
              WHERE t.RestaurantID = r.RestaurantID
                AND t.ValidFrom = CAST(ch.ChangedAt AS DATE)
          );

        -- if CommissionRate changed without a ChangeLog row, use @LoadDate
        INSERT INTO #Timeline (RestaurantID, ValidFrom)
        SELECT r.RestaurantID, @LoadDate
        FROM stg.Restaurants AS r
        JOIN dim.Restaurant AS d
          ON d.RestaurantID = r.RestaurantID
         AND d.IsCurrent = 1
        WHERE EXISTS (SELECT d.CommissionRate EXCEPT SELECT r.CommissionRate)
          AND NOT EXISTS (
              SELECT 1 FROM stg.ChangeLog AS ch
              WHERE ch.TableName = N'Restaurants'
                AND TRY_CONVERT(INT, ch.RecordID) = r.RestaurantID
                AND ch.ColumnName = N'CommissionRate'
                AND CAST(ch.ChangedAt AS DATE) > d.ValidFrom
                AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
          )
          AND NOT EXISTS (
              SELECT 1 FROM #Timeline AS t
              WHERE t.RestaurantID = r.RestaurantID AND t.ValidFrom = @LoadDate
          );

        -- finding the commission rate that was valid on each start date
        SELECT r.RestaurantID,
               r.Name AS RestaurantName,
               normalized.CuisineType,
               c.Name AS City,
               c.Region,
               COALESCE(lastRate.CommissionRate,
                        firstRate.CommissionRate,
                        r.CommissionRate) AS CommissionRate,
               r.IsActive,
               r.JoinedAt AS JoinedDate,
               t.ValidFrom,
               CASE WHEN LEAD(t.ValidFrom) OVER
                         (PARTITION BY r.RestaurantID ORDER BY t.ValidFrom) IS NULL
                    THEN CAST('9999-12-31' AS DATE)
                    ELSE DATEADD(DAY, -1,
                         LEAD(t.ValidFrom) OVER
                         (PARTITION BY r.RestaurantID ORDER BY t.ValidFrom))
               END AS ValidTo,
               CASE WHEN LEAD(t.ValidFrom) OVER
                         (PARTITION BY r.RestaurantID ORDER BY t.ValidFrom) IS NULL
                    THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT) END AS IsCurrent
        INTO #Versions
        FROM stg.Restaurants AS r
        JOIN #Timeline AS t
          ON t.RestaurantID = r.RestaurantID
        LEFT JOIN stg.Cities AS c
          ON c.CityID = r.CityID
        CROSS APPLY (
            SELECT CASE
                     WHEN LOWER(LTRIM(RTRIM(r.CuisineType))) = N'georgian'
                     THEN N'Georgian'
                     ELSE r.CuisineType
                   END AS CuisineType
        ) AS normalized

        -- rate: last change on or before the date
        OUTER APPLY (
            SELECT TOP (1) TRY_CONVERT(DECIMAL(4,3), ch.NewValue) AS CommissionRate
            FROM stg.ChangeLog AS ch
            WHERE ch.TableName = N'Restaurants'
              AND TRY_CONVERT(INT, ch.RecordID) = r.RestaurantID
              AND ch.ColumnName = N'CommissionRate'
              AND CAST(ch.ChangedAt AS DATE) <= t.ValidFrom
              AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
            ORDER BY ch.ChangedAt DESC, ch.ChangeID DESC
        ) AS lastRate

        -- rate: first change after the date, used when no change before
        OUTER APPLY (
            SELECT TOP (1) TRY_CONVERT(DECIMAL(4,3), ch.OldValue) AS CommissionRate
            FROM stg.ChangeLog AS ch
            WHERE ch.TableName = N'Restaurants'
              AND TRY_CONVERT(INT, ch.RecordID) = r.RestaurantID
              AND ch.ColumnName = N'CommissionRate'
              AND CAST(ch.ChangedAt AS DATE) > t.ValidFrom
              AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
            ORDER BY ch.ChangedAt, ch.ChangeID
        ) AS firstRate;

        -- correcting the original project 2 versions from ChangeLog
        UPDATE d
        SET d.CommissionRate = v.CommissionRate,
            d.ValidTo = v.ValidTo,
            d.IsCurrent = v.IsCurrent
        FROM dim.Restaurant AS d
        JOIN #Versions AS v
          ON v.RestaurantID = d.RestaurantID
         AND v.ValidFrom = d.ValidFrom
        WHERE EXISTS (
            SELECT d.CommissionRate, d.ValidTo, d.IsCurrent
            EXCEPT
            SELECT v.CommissionRate, v.ValidTo, v.IsCurrent
        );

        SET @RowsUpdated += @@ROWCOUNT;

        -- closing the current version when a newer one exists
        UPDATE d
        SET d.ValidTo = DATEADD(DAY, -1, nextVersion.NextValidFrom),
            d.IsCurrent = 0
        FROM dim.Restaurant AS d
        CROSS APPLY (
            SELECT MIN(v.ValidFrom) AS NextValidFrom
            FROM #Versions AS v
            WHERE v.RestaurantID = d.RestaurantID
              AND v.ValidFrom > d.ValidFrom
        ) AS nextVersion
        WHERE d.IsCurrent = 1
          AND nextVersion.NextValidFrom IS NOT NULL;

        SET @RowsUpdated += @@ROWCOUNT;

        -- inserting only versions that are not in the dimension yet
        INSERT INTO dim.Restaurant
            (RestaurantID, RestaurantName, CuisineType, City, Region,
             CommissionRate, IsActive, JoinedDate, ValidFrom, ValidTo, IsCurrent)
        SELECT v.RestaurantID, v.RestaurantName, v.CuisineType, v.City, v.Region,
               v.CommissionRate, v.IsActive, v.JoinedDate,
               v.ValidFrom, v.ValidTo, v.IsCurrent
        FROM #Versions AS v
        WHERE NOT EXISTS (
            SELECT 1
            FROM dim.Restaurant AS d
            WHERE d.RestaurantID = v.RestaurantID
              AND d.ValidFrom = v.ValidFrom
        );

        SET @RowsInserted = @@ROWCOUNT;

        COMMIT TRANSACTION;

        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Succeeded',
            RowsRead = @RowsRead,
            RowsInserted = @RowsInserted,
            RowsUpdated = @RowsUpdated,
            RowsRejected = 0
        WHERE LogID = @LogID;
    END TRY

    BEGIN CATCH
        -- rolling back first, then saving error
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Failed',
            RowsRead = @RowsRead,
            RowsInserted = @RowsInserted,
            RowsUpdated = @RowsUpdated,
            ErrorMessage = ERROR_MESSAGE()
        WHERE LogID = @LogID;

        THROW;
    END CATCH;
END;
GO


-- dim.MenuItem
-- type 1: ItemName, Category, CurrentPrice, IsAvailable
-- type 0: RestaurantID
CREATE OR ALTER PROCEDURE etl.usp_LoadDimMenuItem
    @LoadDate DATE
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @LogID INT;
    DECLARE @RowsRead INT = 0;
    DECLARE @RowsInserted INT = 0;
    DECLARE @RowsUpdated INT = 0;
    DECLARE @StartedAt DATETIME2(0) = SYSDATETIME();

    INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, Status)
    VALUES (@LoadDate, N'dim.MenuItem', @StartedAt, N'Running');

    SET @LogID = SCOPE_IDENTITY();

    BEGIN TRY
        -- loading all or nothing
        BEGIN TRANSACTION;

        IF NOT EXISTS (SELECT 1 FROM dim.MenuItem WHERE MenuItemID = -1)
            THROW 50026, 'dim.MenuItem special row -1 is missing.', 1;

        SELECT @RowsRead = COUNT(*)
        FROM stg.MenuItems;

        -- correcting the known Category spelling and logging each fix once per load
        -- case sensitive compare, because the default collation ignores case
        INSERT INTO etl.RejectedRows
            (LoadDate, SourceTable, SourceKey, Reason, Action)
        SELECT @LoadDate,
               N'MenuItems',
               CONVERT(NVARCHAR(50), m.MenuItemID),
               CONCAT(N'Category corrected from "', m.Category,
                      N'" to "', normalized.Category, N'"'),
               N'Fixed'
        FROM stg.MenuItems AS m
        CROSS APPLY (
            SELECT CASE
                     WHEN LOWER(LTRIM(RTRIM(m.Category))) = N'main'
                     THEN N'Main'
                     ELSE m.Category
                   END AS Category
        ) AS normalized
        WHERE m.Category IS NOT NULL
          AND m.Category COLLATE Latin1_General_CS_AS
              <> normalized.Category COLLATE Latin1_General_CS_AS
          AND NOT EXISTS (
              SELECT 1
              FROM etl.RejectedRows AS rr
              WHERE rr.LoadDate = @LoadDate
                AND rr.SourceTable = N'MenuItems'
                AND rr.SourceKey = CONVERT(NVARCHAR(50), m.MenuItemID)
                AND rr.Action = N'Fixed'
                AND rr.Reason COLLATE Latin1_General_CS_AS
                    = CONCAT(N'Category corrected from "', m.Category,
                             N'" to "', normalized.Category, N'"')
                      COLLATE Latin1_General_CS_AS
          );

        -- type 1: overwriting changed values
        -- RestaurantID is type 0, so it is not updated
        UPDATE d
        SET d.ItemName = m.Name,
            d.Category = normalized.Category,
            d.CurrentPrice = m.Price,
            d.IsAvailable = m.IsAvailable
        FROM dim.MenuItem AS d
        JOIN stg.MenuItems AS m
          ON m.MenuItemID = d.MenuItemID
        CROSS APPLY (
            SELECT CASE
                     WHEN LOWER(LTRIM(RTRIM(m.Category))) = N'main'
                     THEN N'Main'
                     ELSE m.Category
                   END AS Category
        ) AS normalized
        WHERE EXISTS (
            SELECT d.ItemName,
                   d.Category COLLATE Latin1_General_CS_AS,
                   d.CurrentPrice, d.IsAvailable
            EXCEPT
            SELECT m.Name,
                   normalized.Category COLLATE Latin1_General_CS_AS,
                   m.Price, m.IsAvailable
        );

        SET @RowsUpdated = @@ROWCOUNT;

        -- inserting new menu items, existing ones are skipped
        INSERT INTO dim.MenuItem
            (MenuItemID, RestaurantID, ItemName, Category, CurrentPrice, IsAvailable)
        SELECT m.MenuItemID,
               m.RestaurantID,
               m.Name,
               normalized.Category,
               m.Price,
               m.IsAvailable
        FROM stg.MenuItems AS m
        CROSS APPLY (
            SELECT CASE
                     WHEN LOWER(LTRIM(RTRIM(m.Category))) = N'main'
                     THEN N'Main'
                     ELSE m.Category
                   END AS Category
        ) AS normalized
        WHERE NOT EXISTS (
            SELECT 1
            FROM dim.MenuItem AS d
            WHERE d.MenuItemID = m.MenuItemID
        );

        SET @RowsInserted = @@ROWCOUNT;

        COMMIT TRANSACTION;

        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Succeeded',
            RowsRead = @RowsRead,
            RowsInserted = @RowsInserted,
            RowsUpdated = @RowsUpdated,
            RowsRejected = 0
        WHERE LogID = @LogID;
    END TRY

    BEGIN CATCH
        -- rolling back first, then saving error
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Failed',
            RowsRead = @RowsRead,
            RowsInserted = @RowsInserted,
            RowsUpdated = @RowsUpdated,
            ErrorMessage = ERROR_MESSAGE()
        WHERE LogID = @LogID;

        THROW;
    END CATCH;
END;
GO


-- dim.Courier
-- type 2: VehicleType
-- type 1: City
-- type 0: HiredDate
CREATE OR ALTER PROCEDURE etl.usp_LoadDimCourier
    @LoadDate DATE
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @LogID INT;
    DECLARE @RowsRead INT = 0;
    DECLARE @RowsInserted INT = 0;
    DECLARE @RowsUpdated INT = 0;
    DECLARE @StartedAt DATETIME2(0) = SYSDATETIME();

    INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, Status)
    VALUES (@LoadDate, N'dim.Courier', @StartedAt, N'Running');

    SET @LogID = SCOPE_IDENTITY();

    BEGIN TRY
        -- loading all or nothing
        BEGIN TRANSACTION;

        DROP TABLE IF EXISTS #Timeline;
        DROP TABLE IF EXISTS #Versions;

        IF NOT EXISTS (SELECT 1 FROM dim.Courier WHERE CourierID = -1 AND IsCurrent = 1 AND ValidFrom = '19000101')
            THROW 50027, 'dim.Courier special row -1 is missing.', 1;
        IF NOT EXISTS (SELECT 1 FROM dim.Courier WHERE CourierID = -2 AND IsCurrent = 1 AND ValidFrom = '19000101')
            THROW 50028, 'dim.Courier special row -2 is missing.', 1;

        SELECT @RowsRead = COUNT(*)
        FROM stg.Couriers;

        -- type 1: overwriting City on all versions of the courier
        UPDATE d
        SET d.City = c.Name
        FROM dim.Courier AS d
        JOIN stg.Couriers AS co
          ON co.CourierID = d.CourierID
        LEFT JOIN stg.Cities AS c
          ON c.CityID = co.CityID
        WHERE EXISTS (
            SELECT d.City
            EXCEPT
            SELECT c.Name
        );

        SET @RowsUpdated += @@ROWCOUNT;

        -- new couriers start on the hired date
        SELECT co.CourierID,
               CAST(co.HiredAt AS DATE) AS ValidFrom
        INTO #Timeline
        FROM stg.Couriers AS co
        WHERE NOT EXISTS (
            SELECT 1 FROM dim.Courier AS d
            WHERE d.CourierID = co.CourierID
        );

        -- adding the original version for couriers loaded in project 2
        INSERT INTO #Timeline (CourierID, ValidFrom)
        SELECT co.CourierID, CAST(co.HiredAt AS DATE)
        FROM stg.Couriers AS co
        JOIN (
            SELECT CourierID
            FROM dim.Courier
            WHERE CourierID > 0
            GROUP BY CourierID
            HAVING COUNT(*) = 1
        ) AS existing
          ON existing.CourierID = co.CourierID
        WHERE NOT EXISTS (
            SELECT 1 FROM #Timeline AS t
            WHERE t.CourierID = co.CourierID
              AND t.ValidFrom = CAST(co.HiredAt AS DATE)
        );

        -- adding history for new couriers
        INSERT INTO #Timeline (CourierID, ValidFrom)
        SELECT DISTINCT co.CourierID, CAST(ch.ChangedAt AS DATE)
        FROM stg.Couriers AS co
        JOIN stg.ChangeLog AS ch
          ON ch.TableName = N'Couriers'
         AND TRY_CONVERT(INT, ch.RecordID) = co.CourierID
         AND ch.ColumnName = N'VehicleType'
        WHERE CAST(ch.ChangedAt AS DATE) > CAST(co.HiredAt AS DATE)
          AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
          AND NOT EXISTS (
              SELECT 1 FROM dim.Courier AS d
              WHERE d.CourierID = co.CourierID
          )
          AND NOT EXISTS (
              SELECT 1 FROM #Timeline AS t
              WHERE t.CourierID = co.CourierID
                AND t.ValidFrom = CAST(ch.ChangedAt AS DATE)
          );

        -- adding only new type 2 versions for existing couriers
        INSERT INTO #Timeline (CourierID, ValidFrom)
        SELECT DISTINCT co.CourierID, CAST(ch.ChangedAt AS DATE)
        FROM stg.Couriers AS co
        JOIN dim.Courier AS d
          ON d.CourierID = co.CourierID
         AND d.IsCurrent = 1
        JOIN stg.ChangeLog AS ch
          ON ch.TableName = N'Couriers'
         AND TRY_CONVERT(INT, ch.RecordID) = co.CourierID
         AND ch.ColumnName = N'VehicleType'
        WHERE CAST(ch.ChangedAt AS DATE) > d.ValidFrom
          AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
          AND NOT EXISTS (
              SELECT 1 FROM dim.Courier AS existing
              WHERE existing.CourierID = co.CourierID
                AND existing.ValidFrom = CAST(ch.ChangedAt AS DATE)
          )
          AND NOT EXISTS (
              SELECT 1 FROM #Timeline AS t
              WHERE t.CourierID = co.CourierID
                AND t.ValidFrom = CAST(ch.ChangedAt AS DATE)
          );

        -- if VehicleType changed without a ChangeLog row, use @LoadDate
        INSERT INTO #Timeline (CourierID, ValidFrom)
        SELECT co.CourierID, @LoadDate
        FROM stg.Couriers AS co
        JOIN dim.Courier AS d
          ON d.CourierID = co.CourierID
         AND d.IsCurrent = 1
        WHERE EXISTS (SELECT d.VehicleType EXCEPT SELECT co.VehicleType)
          AND NOT EXISTS (
              SELECT 1 FROM stg.ChangeLog AS ch
              WHERE ch.TableName = N'Couriers'
                AND TRY_CONVERT(INT, ch.RecordID) = co.CourierID
                AND ch.ColumnName = N'VehicleType'
                AND CAST(ch.ChangedAt AS DATE) > d.ValidFrom
                AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
          )
          AND NOT EXISTS (
              SELECT 1 FROM #Timeline AS t
              WHERE t.CourierID = co.CourierID AND t.ValidFrom = @LoadDate
          );

        -- finding the vehicle that was valid on each start date
        SELECT co.CourierID,
               COALESCE(lastVehicle.NewValue,
                        firstVehicle.OldValue,
                        co.VehicleType) AS VehicleType,
               c.Name AS City,
               co.HiredAt AS HiredDate,
               t.ValidFrom,
               CASE WHEN LEAD(t.ValidFrom) OVER
                         (PARTITION BY co.CourierID ORDER BY t.ValidFrom) IS NULL
                    THEN CAST('9999-12-31' AS DATE)
                    ELSE DATEADD(DAY, -1,
                         LEAD(t.ValidFrom) OVER
                         (PARTITION BY co.CourierID ORDER BY t.ValidFrom))
               END AS ValidTo,
               CASE WHEN LEAD(t.ValidFrom) OVER
                         (PARTITION BY co.CourierID ORDER BY t.ValidFrom) IS NULL
                    THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT) END AS IsCurrent
        INTO #Versions
        FROM stg.Couriers AS co
        JOIN #Timeline AS t
          ON t.CourierID = co.CourierID
        LEFT JOIN stg.Cities AS c
          ON c.CityID = co.CityID

        -- vehicle: last change on or before the date
        OUTER APPLY (
            SELECT TOP (1) ch.NewValue
            FROM stg.ChangeLog AS ch
            WHERE ch.TableName = N'Couriers'
              AND TRY_CONVERT(INT, ch.RecordID) = co.CourierID
              AND ch.ColumnName = N'VehicleType'
              AND CAST(ch.ChangedAt AS DATE) <= t.ValidFrom
              AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
            ORDER BY ch.ChangedAt DESC, ch.ChangeID DESC
        ) AS lastVehicle

        -- vehicle: first change after the date, used when no change before
        OUTER APPLY (
            SELECT TOP (1) ch.OldValue
            FROM stg.ChangeLog AS ch
            WHERE ch.TableName = N'Couriers'
              AND TRY_CONVERT(INT, ch.RecordID) = co.CourierID
              AND ch.ColumnName = N'VehicleType'
              AND CAST(ch.ChangedAt AS DATE) > t.ValidFrom
              AND ch.ChangedAt < DATEADD(DAY, 1, @LoadDate)
            ORDER BY ch.ChangedAt, ch.ChangeID
        ) AS firstVehicle;

        -- correcting the original project 2 versions from ChangeLog
        UPDATE d
        SET d.VehicleType = v.VehicleType,
            d.ValidTo = v.ValidTo,
            d.IsCurrent = v.IsCurrent
        FROM dim.Courier AS d
        JOIN #Versions AS v
          ON v.CourierID = d.CourierID
         AND v.ValidFrom = d.ValidFrom
        WHERE EXISTS (
            SELECT d.VehicleType, d.ValidTo, d.IsCurrent
            EXCEPT
            SELECT v.VehicleType, v.ValidTo, v.IsCurrent
        );

        SET @RowsUpdated += @@ROWCOUNT;

        -- closing the current version when a newer one exists
        UPDATE d
        SET d.ValidTo = DATEADD(DAY, -1, nextVersion.NextValidFrom),
            d.IsCurrent = 0
        FROM dim.Courier AS d
        CROSS APPLY (
            SELECT MIN(v.ValidFrom) AS NextValidFrom
            FROM #Versions AS v
            WHERE v.CourierID = d.CourierID
              AND v.ValidFrom > d.ValidFrom
        ) AS nextVersion
        WHERE d.IsCurrent = 1
          AND nextVersion.NextValidFrom IS NOT NULL;

        SET @RowsUpdated += @@ROWCOUNT;

        -- inserting only versions that are not in the dimension yet
        INSERT INTO dim.Courier
            (CourierID, VehicleType, City, HiredDate,
             ValidFrom, ValidTo, IsCurrent)
        SELECT v.CourierID, v.VehicleType, v.City, v.HiredDate,
               v.ValidFrom, v.ValidTo, v.IsCurrent
        FROM #Versions AS v
        WHERE NOT EXISTS (
            SELECT 1
            FROM dim.Courier AS d
            WHERE d.CourierID = v.CourierID
              AND d.ValidFrom = v.ValidFrom
        );

        SET @RowsInserted = @@ROWCOUNT;

        COMMIT TRANSACTION;

        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Succeeded',
            RowsRead = @RowsRead,
            RowsInserted = @RowsInserted,
            RowsUpdated = @RowsUpdated,
            RowsRejected = 0
        WHERE LogID = @LogID;
    END TRY

    BEGIN CATCH
        -- rolling back first, then saving error
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Failed',
            RowsRead = @RowsRead,
            RowsInserted = @RowsInserted,
            RowsUpdated = @RowsUpdated,
            ErrorMessage = ERROR_MESSAGE()
        WHERE LogID = @LogID;

        THROW;
    END CATCH;
END;
GO
-- STEP 3
USE GemoGoDW;
GO

-- fact.OrderLine
-- one row per row of OrderItems
-- lines do not change after the order is placed, so only new lines are inserted
CREATE OR ALTER PROCEDURE etl.usp_LoadFactOrderLine
    @LoadDate DATE
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @LogID INT;
    DECLARE @RowsRead INT = 0;
    DECLARE @RowsInserted INT = 0;
    DECLARE @RowsRejected INT = 0;
    DECLARE @StartedAt DATETIME2(0) = SYSDATETIME();

    INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, Status)
    VALUES (@LoadDate, N'fact.OrderLine', @StartedAt, N'Running');

    SET @LogID = SCOPE_IDENTITY();

    BEGIN TRY
        -- loading all or nothing
        BEGIN TRANSACTION;

        DROP TABLE IF EXISTS #Lines;
        DROP TABLE IF EXISTS #Keys;
        DROP TABLE IF EXISTS #Issues;

        CREATE TABLE #Issues (
            SourceTable SYSNAME NOT NULL,
            SourceKey   NVARCHAR(50) NOT NULL,
            Reason      NVARCHAR(200) NOT NULL,
            Action      NVARCHAR(10) NOT NULL
        );

        SELECT @RowsRead = COUNT(*)
        FROM stg.OrderItems;

        -- converting and validating first, keys are looked up after
        SELECT oi.OrderID,
               oi.LineNumber,
               oi.MenuItemID,
               oi.Quantity,
               oi.UnitPrice,
               oi.DiscountAmount AS SourceDiscount,
               CASE WHEN oi.DiscountAmount IS NULL OR oi.DiscountAmount < 0
                    THEN CAST(0 AS DECIMAL(8,2))
                    ELSE oi.DiscountAmount
               END AS DiscountAmount,
               o.CustomerID,
               o.RestaurantID,
               CAST(o.PlacedAt AS DATE) AS OrderDate,
               LTRIM(RTRIM(o.PaymentMethod)) AS PaymentMethod,
               CASE WHEN NULLIF(LTRIM(RTRIM(o.PromoCode)), N'') IS NULL
                    THEN N'No' ELSE N'Yes' END AS HasPromo,
               CASE o.IsScheduled WHEN 1 THEN N'Yes' WHEN 0 THEN N'No' END AS IsScheduled,
               CONCAT(oi.OrderID, N'/', oi.LineNumber) AS SourceKey,
               CASE
                   WHEN oi.OrderID IS NULL OR oi.LineNumber IS NULL
                       THEN N'OrderID or LineNumber is missing'
                   WHEN oi.CopyNo > 1
                       THEN N'Same OrderID and LineNumber appears more than once'
                   WHEN o.OrderID IS NULL
                       THEN N'Order is not in Orders'
                   WHEN o.PlacedAt IS NULL
                       THEN N'PlacedAt of the order is missing'
                   WHEN oi.Quantity IS NULL OR oi.Quantity <= 0
                       THEN CONCAT(N'Quantity is ',
                                   COALESCE(CONVERT(NVARCHAR(20), oi.Quantity), N'NULL'),
                                   N', nothing was sold')
                   WHEN oi.UnitPrice IS NULL OR oi.UnitPrice < 0
                       THEN N'UnitPrice is missing or negative'
               END AS RejectReason
        INTO #Lines
        FROM (
            SELECT s.*,
                   ROW_NUMBER() OVER (PARTITION BY s.OrderID, s.LineNumber
                                      ORDER BY (SELECT NULL)) AS CopyNo
            FROM stg.OrderItems AS s
        ) AS oi
        LEFT JOIN stg.Orders AS o
          ON o.OrderID = oi.OrderID;

        INSERT INTO #Issues (SourceTable, SourceKey, Reason, Action)
        SELECT N'OrderItems', l.SourceKey, l.RejectReason, N'Rejected'
        FROM #Lines AS l
        WHERE l.RejectReason IS NOT NULL;

        INSERT INTO #Issues (SourceTable, SourceKey, Reason, Action)
        SELECT N'OrderItems', l.SourceKey,
               CONCAT(N'DiscountAmount ',
                      COALESCE(CONVERT(NVARCHAR(20), l.SourceDiscount), N'NULL'),
                      N' set to 0'),
               N'Defaulted'
        FROM #Lines AS l
        WHERE l.RejectReason IS NULL
          AND (l.SourceDiscount IS NULL OR l.SourceDiscount < 0);

        -- loaded as it is, NetAmount of this line will be negative
        INSERT INTO #Issues (SourceTable, SourceKey, Reason, Action)
        SELECT N'OrderItems', l.SourceKey,
               N'DiscountAmount is larger than Quantity x UnitPrice',
               N'Flagged'
        FROM #Lines AS l
        WHERE l.RejectReason IS NULL
          AND l.DiscountAmount > l.Quantity * l.UnitPrice;

        -- keys "as it was": the version valid on the order date
        SELECT l.OrderID,
               l.LineNumber,
               l.SourceKey,
               l.RestaurantID,
               l.Quantity,
               l.UnitPrice,
               l.DiscountAmount,
               d.DateKey,
               c.CustomerKey,
               r.RestaurantKey,
               m.MenuItemKey,
               m.RestaurantID AS ItemRestaurantID,
               f.OrderFlagsKey
        INTO #Keys
        FROM #Lines AS l
        LEFT JOIN dim.[Date] AS d
          ON d.FullDate = l.OrderDate
        LEFT JOIN dim.Customer AS c
          ON c.CustomerID = l.CustomerID
         AND l.OrderDate BETWEEN c.ValidFrom AND c.ValidTo
        LEFT JOIN dim.Restaurant AS r
          ON r.RestaurantID = l.RestaurantID
         AND l.OrderDate BETWEEN r.ValidFrom AND r.ValidTo
        LEFT JOIN dim.MenuItem AS m
          ON m.MenuItemID = l.MenuItemID
        LEFT JOIN dim.OrderFlags AS f
          ON f.PaymentMethod = l.PaymentMethod
         AND f.HasPromo = l.HasPromo
         AND f.IsScheduled = l.IsScheduled
        WHERE l.RejectReason IS NULL;

        -- a key that is not found gets -1
        INSERT INTO #Issues (SourceTable, SourceKey, Reason, Action)
        SELECT N'OrderItems', k.SourceKey, x.Reason, N'Defaulted'
        FROM #Keys AS k
        CROSS APPLY (VALUES
            (CASE WHEN k.DateKey IS NULL
                  THEN N'Order date is not in dim.Date, OrderDateKey set to -1' END),
            (CASE WHEN k.CustomerKey IS NULL
                  THEN N'No customer version on the order date, CustomerKey set to -1' END),
            (CASE WHEN k.RestaurantKey IS NULL
                  THEN N'No restaurant version on the order date, RestaurantKey set to -1' END),
            (CASE WHEN k.MenuItemKey IS NULL
                  THEN N'Menu item not found, MenuItemKey set to -1' END),
            (CASE WHEN k.OrderFlagsKey IS NULL
                  THEN N'Unknown payment method or flags, OrderFlagsKey set to -1' END)
        ) AS x (Reason)
        WHERE x.Reason IS NOT NULL;

        INSERT INTO #Issues (SourceTable, SourceKey, Reason, Action)
        SELECT N'OrderItems', k.SourceKey,
               N'Menu item belongs to another restaurant than the order',
               N'Flagged'
        FROM #Keys AS k
        WHERE k.ItemRestaurantID <> k.RestaurantID;

        -- each problem is logged only once, whatever night it was found
        INSERT INTO etl.RejectedRows (LoadDate, SourceTable, SourceKey, Reason, Action)
        SELECT DISTINCT @LoadDate, i.SourceTable, i.SourceKey, i.Reason, i.Action
        FROM #Issues AS i
        WHERE NOT EXISTS (
            SELECT 1
            FROM etl.RejectedRows AS rr
            WHERE rr.SourceTable = i.SourceTable
              AND rr.SourceKey = i.SourceKey
              AND rr.Reason = i.Reason
              AND rr.Action = i.Action
        );

        -- lines read tonight that are not loaded
        SELECT @RowsRejected = COUNT(*)
        FROM #Lines
        WHERE RejectReason IS NOT NULL;

        INSERT INTO fact.OrderLine
            (OrderID, LineNumber, OrderDateKey, CustomerKey, RestaurantKey,
             MenuItemKey, OrderFlagsKey, Quantity, UnitPrice,
             GrossAmount, DiscountAmount, NetAmount)
        SELECT k.OrderID,
               k.LineNumber,
               ISNULL(k.DateKey, -1),
               ISNULL(k.CustomerKey, -1),
               ISNULL(k.RestaurantKey, -1),
               ISNULL(k.MenuItemKey, -1),
               ISNULL(k.OrderFlagsKey, -1),
               k.Quantity,
               k.UnitPrice,
               k.Quantity * k.UnitPrice,
               k.DiscountAmount,
               k.Quantity * k.UnitPrice - k.DiscountAmount
        FROM #Keys AS k
        WHERE NOT EXISTS (
            SELECT 1
            FROM fact.OrderLine AS f
            WHERE f.OrderID = k.OrderID
              AND f.LineNumber = k.LineNumber
        );

        SET @RowsInserted = @@ROWCOUNT;

        COMMIT TRANSACTION;

        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Succeeded',
            RowsRead = @RowsRead,
            RowsInserted = @RowsInserted,
            RowsUpdated = 0,
            RowsRejected = @RowsRejected
        WHERE LogID = @LogID;
    END TRY

    BEGIN CATCH
        -- rolling back first, then saving error
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Failed',
            RowsRead = @RowsRead,
            RowsInserted = @RowsInserted,
            RowsUpdated = 0,
            RowsRejected = @RowsRejected,
            ErrorMessage = ERROR_MESSAGE()
        WHERE LogID = @LogID;

        THROW;
    END CATCH;
END;
GO


-- fact.OrderDelivery
-- accumulating snapshot, one row per order
-- new orders are inserted, changed orders are updated, unchanged orders are not touched
-- must run after fact.OrderLine, ItemCount and FoodAmount come from the loaded lines
CREATE OR ALTER PROCEDURE etl.usp_LoadFactOrderDelivery
    @LoadDate DATE
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @LogID INT;
    DECLARE @RowsRead INT = 0;
    DECLARE @RowsInserted INT = 0;
    DECLARE @RowsUpdated INT = 0;
    DECLARE @RowsRejected INT = 0;
    DECLARE @StartedAt DATETIME2(0) = SYSDATETIME();

    INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, Status)
    VALUES (@LoadDate, N'fact.OrderDelivery', @StartedAt, N'Running');

    SET @LogID = SCOPE_IDENTITY();

    BEGIN TRY
        -- loading all or nothing
        BEGIN TRANSACTION;

        DROP TABLE IF EXISTS #Phones;
        DROP TABLE IF EXISTS #Orders;
        DROP TABLE IF EXISTS #Delivery;
        DROP TABLE IF EXISTS #Issues;

        CREATE TABLE #Issues (
            SourceTable SYSNAME NOT NULL,
            SourceKey   NVARCHAR(50) NOT NULL,
            Reason      NVARCHAR(200) NOT NULL,
            Action      NVARCHAR(10) NOT NULL
        );

        SELECT @RowsRead = COUNT(*)
        FROM stg.Orders;

        -- customer findings of project 2 are checked here, because Q9 counts customers from this fact
        -- phone is not loaded, it is fixed in staging only so customers can be compared
        SELECT c.CustomerID,
               c.Phone AS OldPhone,
               p.Phone AS NewPhone
        INTO #Phones
        FROM stg.Customers AS c
        CROSS APPLY (
            SELECT REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(
                       c.Phone, N' ', N''), N'-', N''), N'+', N''), N'(', N''), N')', N'') AS Digits
        ) AS d
        CROSS APPLY (
            SELECT CASE WHEN LEN(d.Digits) = 12 AND LEFT(d.Digits, 3) = N'995'
                        THEN STUFF(d.Digits, 1, 3, N'')
                        ELSE d.Digits
                   END AS Phone
        ) AS p
        WHERE c.Phone IS NOT NULL
          AND c.Phone <> p.Phone;

        INSERT INTO #Issues (SourceTable, SourceKey, Reason, Action)
        SELECT N'Customers', CONVERT(NVARCHAR(50), ph.CustomerID),
               CONCAT(N'Phone "', ph.OldPhone, N'" changed to "', ph.NewPhone, N'" in staging'),
               N'Fixed'
        FROM #Phones AS ph;

        UPDATE c
        SET c.Phone = ph.NewPhone
        FROM stg.Customers AS c
        JOIN #Phones AS ph
          ON ph.CustomerID = c.CustomerID;

        -- both customers are kept, the business has to decide
        INSERT INTO #Issues (SourceTable, SourceKey, Reason, Action)
        SELECT N'Customers', CONVERT(NVARCHAR(50), b.CustomerID),
               CONCAT(N'Possible duplicate of customer ', a.CustomerID, N' (same name and phone)'),
               N'Flagged'
        FROM stg.Customers AS a
        JOIN stg.Customers AS b
          ON b.CustomerID > a.CustomerID
         AND b.Phone = a.Phone
         AND LOWER(LTRIM(RTRIM(b.FullName))) = LOWER(LTRIM(RTRIM(a.FullName)));

        INSERT INTO #Issues (SourceTable, SourceKey, Reason, Action)
        SELECT N'Customers', CONVERT(NVARCHAR(50), c.CustomerID),
               N'Email is NULL, not loaded, reported to the source team',
               N'Flagged'
        FROM stg.Customers AS c
        WHERE NULLIF(LTRIM(RTRIM(c.Email)), N'') IS NULL;

        -- converting and cleaning the order values
        SELECT o.OrderID,
               ISNULL(NULLIF(LTRIM(RTRIM(o.Status)), N''), N'Unknown') AS OrderStatus,
               o.CustomerID,
               o.RestaurantID,
               o.CourierID,
               o.PlacedAt,
               o.AcceptedAt,
               o.PickedUpAt,
               o.DeliveredAt,
               o.CancelledAt,
               CAST(o.PlacedAt AS DATE) AS OrderDate,
               LTRIM(RTRIM(o.PaymentMethod)) AS PaymentMethod,
               CASE WHEN NULLIF(LTRIM(RTRIM(o.PromoCode)), N'') IS NULL
                    THEN N'No' ELSE N'Yes' END AS HasPromo,
               CASE o.IsScheduled WHEN 1 THEN N'Yes' WHEN 0 THEN N'No' END AS IsScheduled,
               o.DeliveryFee AS SourceFee,
               o.TipAmount AS SourceTip,
               CASE WHEN o.DeliveryFee IS NULL OR o.DeliveryFee < 0
                    THEN CAST(0 AS DECIMAL(6,2)) ELSE o.DeliveryFee END AS DeliveryFee,
               CASE WHEN o.TipAmount IS NULL OR o.TipAmount < 0
                    THEN CAST(0 AS DECIMAL(6,2)) ELSE o.TipAmount END AS TipAmount,
               rt.IsRated,
               rt.RestaurantStars AS SourceRestaurantStars,
               rt.CourierStars AS SourceCourierStars,
               CASE WHEN rt.RestaurantStars BETWEEN 1 AND 5 THEN rt.RestaurantStars END AS RestaurantStars,
               CASE WHEN rt.CourierStars BETWEEN 1 AND 5 THEN rt.CourierStars END AS CourierStars
        INTO #Orders
        FROM stg.Orders AS o
        OUTER APPLY (
            SELECT TOP (1) 1 AS IsRated, r.RestaurantStars, r.CourierStars
            FROM stg.Ratings AS r
            WHERE r.OrderID = o.OrderID
            ORDER BY r.RatedAt DESC
        ) AS rt
        WHERE o.OrderID IS NOT NULL;

        INSERT INTO #Issues (SourceTable, SourceKey, Reason, Action)
        SELECT N'Orders', N'NULL', N'OrderID is missing', N'Rejected'
        FROM stg.Orders
        WHERE OrderID IS NULL;

        SET @RowsRejected = @@ROWCOUNT;

        INSERT INTO #Issues (SourceTable, SourceKey, Reason, Action)
        SELECT N'Orders', CONVERT(NVARCHAR(50), o.OrderID), x.Reason, x.Action
        FROM #Orders AS o
        CROSS APPLY (VALUES
            (CASE WHEN o.OrderStatus = N'Delivered' AND o.DeliveredAt IS NULL
                  THEN N'Status is Delivered but DeliveredAt is NULL, DeliveredDateKey set to -1' END,
             N'Defaulted'),
            (CASE WHEN o.OrderStatus = N'Cancelled' AND o.CancelledAt IS NULL
                  THEN N'Status is Cancelled but CancelledAt is NULL, CancelledDateKey set to -1' END,
             N'Defaulted'),
            (CASE WHEN o.OrderStatus NOT IN (N'Placed', N'Accepted', N'PickedUp', N'Delivered', N'Cancelled')
                  THEN CONCAT(N'Unknown status "', o.OrderStatus, N'"') END,
             N'Flagged'),
            (CASE WHEN o.AcceptedAt < o.PlacedAt
                  THEN N'AcceptedAt is earlier than PlacedAt, MinutesToAccept not loaded' END,
             N'Flagged'),
            (CASE WHEN o.PickedUpAt < o.AcceptedAt OR o.PickedUpAt < o.PlacedAt
                  THEN N'PickedUpAt is earlier than AcceptedAt or PlacedAt, MinutesToPickUp not loaded' END,
             N'Flagged'),
            (CASE WHEN o.DeliveredAt < o.PickedUpAt
                  THEN N'DeliveredAt is earlier than PickedUpAt, MinutesToDeliver not loaded'
                  WHEN o.DeliveredAt < o.AcceptedAt OR o.DeliveredAt < o.PlacedAt
                  THEN N'DeliveredAt is earlier than AcceptedAt or PlacedAt, MinutesToDeliver not loaded' END,
             N'Flagged'),
            (CASE WHEN o.CancelledAt < o.PlacedAt
                  THEN N'CancelledAt is earlier than PlacedAt' END,
             N'Flagged'),
            (CASE WHEN o.SourceFee IS NULL OR o.SourceFee < 0
                  THEN CONCAT(N'DeliveryFee ', COALESCE(CONVERT(NVARCHAR(20), o.SourceFee), N'NULL'),
                              N' is missing or negative, set to 0') END,
             N'Defaulted'),
            (CASE WHEN o.SourceTip IS NULL OR o.SourceTip < 0
                  THEN CONCAT(N'TipAmount ', COALESCE(CONVERT(NVARCHAR(20), o.SourceTip), N'NULL'),
                              N' is missing or negative, set to 0') END,
             N'Defaulted')
        ) AS x (Reason, Action)
        WHERE x.Reason IS NOT NULL;

        INSERT INTO #Issues (SourceTable, SourceKey, Reason, Action)
        SELECT N'Ratings', CONVERT(NVARCHAR(50), o.OrderID), x.Reason, x.Action
        FROM #Orders AS o
        CROSS APPLY (VALUES
            (CASE WHEN o.SourceRestaurantStars IS NOT NULL AND o.RestaurantStars IS NULL
                  THEN CONCAT(N'RestaurantStars ', o.SourceRestaurantStars,
                              N' is outside 1 to 5, set to NULL') END,
             N'Defaulted'),
            (CASE WHEN o.SourceCourierStars IS NOT NULL AND o.CourierStars IS NULL
                  THEN CONCAT(N'CourierStars ', o.SourceCourierStars,
                              N' is outside 1 to 5, set to NULL') END,
             N'Defaulted'),
            (CASE WHEN o.IsRated = 1 AND o.OrderStatus <> N'Delivered'
                  THEN N'Rating for an order that is not delivered' END,
             N'Flagged')
        ) AS x (Reason, Action)
        WHERE x.Reason IS NOT NULL;

        -- -1 = stage still to come, -2 = stage can never happen (project 2, step 2c)
        SELECT o.OrderID,
               ISNULL(dp.DateKey, -1) AS PlacedDateKey,
               CASE WHEN o.AcceptedAt IS NOT NULL THEN ISNULL(da.DateKey, -1)
                    WHEN o.OrderStatus = N'Cancelled' THEN -2
                    ELSE -1
               END AS AcceptedDateKey,
               CASE WHEN o.PickedUpAt IS NOT NULL THEN ISNULL(du.DateKey, -1)
                    WHEN o.OrderStatus = N'Cancelled' THEN -2
                    ELSE -1
               END AS PickedUpDateKey,
               CASE WHEN o.DeliveredAt IS NOT NULL THEN ISNULL(dd.DateKey, -1)
                    WHEN o.OrderStatus = N'Cancelled' THEN -2
                    ELSE -1
               END AS DeliveredDateKey,
               CASE WHEN o.CancelledAt IS NOT NULL THEN ISNULL(dc.DateKey, -1)
                    WHEN o.OrderStatus = N'Delivered' THEN -2
                    ELSE -1
               END AS CancelledDateKey,
               ISNULL(c.CustomerKey, -1) AS CustomerKey,
               ISNULL(r.RestaurantKey, -1) AS RestaurantKey,
               -- no courier on a cancelled order means there will never be one
               CASE WHEN o.CourierID IS NULL
                    THEN CASE WHEN o.OrderStatus = N'Cancelled' THEN -2 ELSE -1 END
                    ELSE ISNULL(co.CourierKey, -1)
               END AS CourierKey,
               ISNULL(f.OrderFlagsKey, -1) AS OrderFlagsKey,
               CAST(o.OrderStatus AS NVARCHAR(12)) AS OrderStatus,
               ISNULL(li.ItemCount, 0) AS ItemCount,
               ISNULL(li.FoodAmount, 0) AS FoodAmount,
               o.DeliveryFee,
               o.TipAmount,
               -- a time that is missing or earlier than the stage before gives NULL
               CASE WHEN o.AcceptedAt >= o.PlacedAt
                    THEN DATEDIFF(MINUTE, o.PlacedAt, o.AcceptedAt)
               END AS MinutesToAccept,
               CASE WHEN o.PickedUpAt >= o.PlacedAt
                     AND (o.AcceptedAt IS NULL OR o.PickedUpAt >= o.AcceptedAt)
                    THEN DATEDIFF(MINUTE, o.PlacedAt, o.PickedUpAt)
               END AS MinutesToPickUp,
               CASE WHEN o.DeliveredAt >= o.PlacedAt
                     AND (o.AcceptedAt IS NULL OR o.DeliveredAt >= o.AcceptedAt)
                     AND (o.PickedUpAt IS NULL OR o.DeliveredAt >= o.PickedUpAt)
                    THEN DATEDIFF(MINUTE, o.PlacedAt, o.DeliveredAt)
               END AS MinutesToDeliver,
               CAST(o.RestaurantStars AS INT) AS RestaurantStars,
               CAST(o.CourierStars AS INT) AS CourierStars,
               o.CourierID
        INTO #Delivery
        FROM #Orders AS o
        LEFT JOIN dim.[Date] AS dp ON dp.FullDate = o.OrderDate
        LEFT JOIN dim.[Date] AS da ON da.FullDate = CAST(o.AcceptedAt AS DATE)
        LEFT JOIN dim.[Date] AS du ON du.FullDate = CAST(o.PickedUpAt AS DATE)
        LEFT JOIN dim.[Date] AS dd ON dd.FullDate = CAST(o.DeliveredAt AS DATE)
        LEFT JOIN dim.[Date] AS dc ON dc.FullDate = CAST(o.CancelledAt AS DATE)
        LEFT JOIN dim.Customer AS c
          ON c.CustomerID = o.CustomerID
         AND o.OrderDate BETWEEN c.ValidFrom AND c.ValidTo
        LEFT JOIN dim.Restaurant AS r
          ON r.RestaurantID = o.RestaurantID
         AND o.OrderDate BETWEEN r.ValidFrom AND r.ValidTo
        LEFT JOIN dim.Courier AS co
          ON co.CourierID = o.CourierID
         AND o.OrderDate BETWEEN co.ValidFrom AND co.ValidTo
        LEFT JOIN dim.OrderFlags AS f
          ON f.PaymentMethod = o.PaymentMethod
         AND f.HasPromo = o.HasPromo
         AND f.IsScheduled = o.IsScheduled
        OUTER APPLY (
            SELECT SUM(fl.Quantity) AS ItemCount,
                   SUM(fl.NetAmount) AS FoodAmount
            FROM fact.OrderLine AS fl
            WHERE fl.OrderID = o.OrderID
        ) AS li;

        INSERT INTO #Issues (SourceTable, SourceKey, Reason, Action)
        SELECT N'Orders', CONVERT(NVARCHAR(50), d.OrderID), x.Reason, N'Defaulted'
        FROM #Delivery AS d
        CROSS APPLY (VALUES
            (CASE WHEN d.PlacedDateKey = -1
                  THEN N'Order date is not in dim.Date, PlacedDateKey set to -1' END),
            (CASE WHEN d.CustomerKey = -1
                  THEN N'No customer version on the order date, CustomerKey set to -1' END),
            (CASE WHEN d.RestaurantKey = -1
                  THEN N'No restaurant version on the order date, RestaurantKey set to -1' END),
            (CASE WHEN d.CourierKey = -1 AND d.CourierID IS NOT NULL
                  THEN N'No courier version on the order date, CourierKey set to -1' END),
            (CASE WHEN d.OrderFlagsKey = -1
                  THEN N'Unknown payment method or flags, OrderFlagsKey set to -1' END)
        ) AS x (Reason)
        WHERE x.Reason IS NOT NULL;

        -- restaurant in another city than the customer lived in on the order date
        -- Rustavi is next to Tbilisi, so these orders are normal
        INSERT INTO #Issues (SourceTable, SourceKey, Reason, Action)
        SELECT N'Orders', CONVERT(NVARCHAR(50), d.OrderID),
               CONCAT(N'Customer lives in ', c.City, N' but the restaurant is in ', r.City),
               N'Flagged'
        FROM #Delivery AS d
        JOIN dim.Customer AS c
          ON c.CustomerKey = d.CustomerKey
        JOIN dim.Restaurant AS r
          ON r.RestaurantKey = d.RestaurantKey
        WHERE d.CustomerKey > 0
          AND d.RestaurantKey > 0
          AND c.City <> r.City
          AND NOT EXISTS (
              SELECT 1
              FROM (VALUES (N'Rustavi', N'Tbilisi'),
                           (N'Tbilisi', N'Rustavi')) AS n (CustomerCity, RestaurantCity)
              WHERE n.CustomerCity = c.City
                AND n.RestaurantCity = r.City
          );

        -- each problem is logged only once, whatever night it was found
        INSERT INTO etl.RejectedRows (LoadDate, SourceTable, SourceKey, Reason, Action)
        SELECT DISTINCT @LoadDate, i.SourceTable, i.SourceKey, i.Reason, i.Action
        FROM #Issues AS i
        WHERE NOT EXISTS (
            SELECT 1
            FROM etl.RejectedRows AS rr
            WHERE rr.SourceTable = i.SourceTable
              AND rr.SourceKey = i.SourceKey
              AND rr.Reason = i.Reason
              AND rr.Action = i.Action
        );

        -- updating only orders that really changed
        UPDATE f
        SET f.PlacedDateKey = d.PlacedDateKey,
            f.AcceptedDateKey = d.AcceptedDateKey,
            f.PickedUpDateKey = d.PickedUpDateKey,
            f.DeliveredDateKey = d.DeliveredDateKey,
            f.CancelledDateKey = d.CancelledDateKey,
            f.CustomerKey = d.CustomerKey,
            f.RestaurantKey = d.RestaurantKey,
            f.CourierKey = d.CourierKey,
            f.OrderFlagsKey = d.OrderFlagsKey,
            f.OrderStatus = d.OrderStatus,
            f.ItemCount = d.ItemCount,
            f.FoodAmount = d.FoodAmount,
            f.DeliveryFee = d.DeliveryFee,
            f.TipAmount = d.TipAmount,
            f.MinutesToAccept = d.MinutesToAccept,
            f.MinutesToPickUp = d.MinutesToPickUp,
            f.MinutesToDeliver = d.MinutesToDeliver,
            f.RestaurantStars = d.RestaurantStars,
            f.CourierStars = d.CourierStars
        FROM fact.OrderDelivery AS f
        JOIN #Delivery AS d
          ON d.OrderID = f.OrderID
        WHERE EXISTS (
            SELECT f.PlacedDateKey, f.AcceptedDateKey, f.PickedUpDateKey,
                   f.DeliveredDateKey, f.CancelledDateKey,
                   f.CustomerKey, f.RestaurantKey, f.CourierKey, f.OrderFlagsKey,
                   f.OrderStatus, f.ItemCount, f.FoodAmount, f.DeliveryFee, f.TipAmount,
                   f.MinutesToAccept, f.MinutesToPickUp, f.MinutesToDeliver,
                   f.RestaurantStars, f.CourierStars
            EXCEPT
            SELECT d.PlacedDateKey, d.AcceptedDateKey, d.PickedUpDateKey,
                   d.DeliveredDateKey, d.CancelledDateKey,
                   d.CustomerKey, d.RestaurantKey, d.CourierKey, d.OrderFlagsKey,
                   d.OrderStatus, d.ItemCount, d.FoodAmount, d.DeliveryFee, d.TipAmount,
                   d.MinutesToAccept, d.MinutesToPickUp, d.MinutesToDeliver,
                   d.RestaurantStars, d.CourierStars
        );

        SET @RowsUpdated = @@ROWCOUNT;

        INSERT INTO fact.OrderDelivery
            (OrderID, PlacedDateKey, AcceptedDateKey, PickedUpDateKey,
             DeliveredDateKey, CancelledDateKey,
             CustomerKey, RestaurantKey, CourierKey, OrderFlagsKey,
             OrderStatus, ItemCount, FoodAmount, DeliveryFee, TipAmount,
             MinutesToAccept, MinutesToPickUp, MinutesToDeliver,
             RestaurantStars, CourierStars)
        SELECT d.OrderID, d.PlacedDateKey, d.AcceptedDateKey, d.PickedUpDateKey,
               d.DeliveredDateKey, d.CancelledDateKey,
               d.CustomerKey, d.RestaurantKey, d.CourierKey, d.OrderFlagsKey,
               d.OrderStatus, d.ItemCount, d.FoodAmount, d.DeliveryFee, d.TipAmount,
               d.MinutesToAccept, d.MinutesToPickUp, d.MinutesToDeliver,
               d.RestaurantStars, d.CourierStars
        FROM #Delivery AS d
        WHERE NOT EXISTS (
            SELECT 1
            FROM fact.OrderDelivery AS f
            WHERE f.OrderID = d.OrderID
        );

        SET @RowsInserted = @@ROWCOUNT;

        COMMIT TRANSACTION;

        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Succeeded',
            RowsRead = @RowsRead,
            RowsInserted = @RowsInserted,
            RowsUpdated = @RowsUpdated,
            RowsRejected = @RowsRejected
        WHERE LogID = @LogID;
    END TRY

    BEGIN CATCH
        -- rolling back first, then saving error
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Failed',
            RowsRead = @RowsRead,
            RowsInserted = @RowsInserted,
            RowsUpdated = @RowsUpdated,
            RowsRejected = @RowsRejected,
            ErrorMessage = ERROR_MESSAGE()
        WHERE LogID = @LogID;

        THROW;
    END CATCH;
END;
GO


-- STEP 4
USE GemoGoDW;
GO

/* ------------------------------------------------------------------------
   4c. etl.usp_CheckLoad — the reconciliation checks that stop the night.

   It is created before etl.usp_RunNightly only so that the whole script runs
   from top to bottom with F5; the night calls it as its last step.
   Every failed check raises an error in the range 50010-50099 and the night
   stops, so a wrong warehouse is never reported as a good night.
   The checks are read-only, so they need no transaction of their own.
   ------------------------------------------------------------------------ */
CREATE OR ALTER PROCEDURE etl.usp_CheckLoad
    @LoadDate DATE
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @LogID INT;
    DECLARE @StartedAt DATETIME2(0) = SYSDATETIME();
    DECLARE @RowsRead INT = 0;
    DECLARE @Message NVARCHAR(2000);

    -- the log row is written outside any transaction, so it survives a rollback
    INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, Status)
    VALUES (@LoadDate, N'Checks', @StartedAt, N'Running');

    SET @LogID = SCOPE_IDENTITY();

    BEGIN TRY
        -- the checks reconcile the warehouse with the source, so they read
        -- GemoGoDB through three-part names and never change it
        SELECT @RowsRead =
               (SELECT COUNT(*) FROM GemoGoDB.dbo.Orders)
             + (SELECT COUNT(*) FROM GemoGoDB.dbo.OrderItems);

        ---------------------------------------------------------------------
        -- Check 1 (50010): one row per source order in fact.OrderDelivery
        ---------------------------------------------------------------------
        DECLARE @MissingOrders INT, @UnknownOrders INT, @DuplicateOrders INT;

        SELECT @MissingOrders = COUNT(*)
        FROM GemoGoDB.dbo.Orders AS o
        WHERE NOT EXISTS (SELECT 1 FROM fact.OrderDelivery AS f
                          WHERE f.OrderID = o.OrderID);

        SELECT @UnknownOrders = COUNT(*)
        FROM fact.OrderDelivery AS f
        WHERE NOT EXISTS (SELECT 1 FROM GemoGoDB.dbo.Orders AS o
                          WHERE o.OrderID = f.OrderID);

        SELECT @DuplicateOrders = COUNT(*)
        FROM (SELECT OrderID
              FROM fact.OrderDelivery
              GROUP BY OrderID
              HAVING COUNT(*) > 1) AS d;

        IF @MissingOrders > 0 OR @UnknownOrders > 0 OR @DuplicateOrders > 0
        BEGIN
            SET @Message = CONCAT(
                N'Check 1 failed for ', CONVERT(NVARCHAR(10), @LoadDate),
                N': fact.OrderDelivery must hold exactly one row per order of ',
                N'GemoGoDB.dbo.Orders. Orders missing from the fact: ', @MissingOrders,
                N'; fact rows with no source order: ', @UnknownOrders,
                N'; orders loaded more than once: ', @DuplicateOrders, N'.');
            THROW 50010, @Message, 1;
        END;

        ---------------------------------------------------------------------
        -- Check 2 (50020): every source order line is loaded or rejected
        ---------------------------------------------------------------------
        DECLARE @LostLines INT, @LostExample NVARCHAR(50);

        SELECT @LostLines = COUNT(*),
               @LostExample = MIN(CONCAT(oi.OrderID, N'/', oi.LineNumber))
        FROM GemoGoDB.dbo.OrderItems AS oi
        WHERE NOT EXISTS (SELECT 1 FROM fact.OrderLine AS f
                          WHERE f.OrderID = oi.OrderID
                            AND f.LineNumber = oi.LineNumber)
          AND NOT EXISTS (SELECT 1 FROM etl.RejectedRows AS r
                          WHERE r.SourceTable = N'OrderItems'
                            AND r.Action = N'Rejected'
                            AND r.SourceKey = CONCAT(oi.OrderID, N'/', oi.LineNumber));

        IF @LostLines > 0
        BEGIN
            SET @Message = CONCAT(
                N'Check 2 failed for ', CONVERT(NVARCHAR(10), @LoadDate),
                N': ', @LostLines, N' row(s) of GemoGoDB.dbo.OrderItems are neither in ',
                N'fact.OrderLine nor in etl.RejectedRows as Rejected, for example line ',
                @LostExample, N'.');
            THROW 50020, @Message, 1;
        END;

        ---------------------------------------------------------------------
        -- Check 3 (50030): the money of fact.OrderLine equals the source
        -- The expected sum uses the same data quality rule as the load: a
        -- missing or negative discount counts as 0, otherwise a corrected
        -- row would look like a loading error.
        ---------------------------------------------------------------------
        DECLARE @FactNet DECIMAL(19,2), @SourceNet DECIMAL(19,2);

        SELECT @FactNet = ISNULL(SUM(NetAmount), 0)
        FROM fact.OrderLine;

        SELECT @SourceNet = ISNULL(SUM(oi.Quantity * oi.UnitPrice
                                       - CASE WHEN oi.DiscountAmount IS NULL
                                                OR oi.DiscountAmount < 0
                                              THEN 0 ELSE oi.DiscountAmount END), 0)
        FROM GemoGoDB.dbo.OrderItems AS oi
        WHERE NOT EXISTS (SELECT 1 FROM etl.RejectedRows AS r
                          WHERE r.SourceTable = N'OrderItems'
                            AND r.Action = N'Rejected'
                            AND r.SourceKey = CONCAT(oi.OrderID, N'/', oi.LineNumber));

        -- the tolerance only absorbs rounding, not a missing or doubled line
        IF ABS(@FactNet - @SourceNet) > 0.005
        BEGIN
            SET @Message = CONCAT(
                N'Check 3 failed for ', CONVERT(NVARCHAR(10), @LoadDate),
                N': SUM(NetAmount) of fact.OrderLine is ',
                CONVERT(NVARCHAR(30), @FactNet),
                N' but the loaded source lines give ',
                CONVERT(NVARCHAR(30), @SourceNet),
                N' (difference ', CONVERT(NVARCHAR(30), @FactNet - @SourceNet), N').');
            THROW 50030, @Message, 1;
        END;

        ---------------------------------------------------------------------
        -- Check 4 (50040): at most 5% of the rows read tonight were rejected
        -- Only the steps that can reject a row are counted, and only their
        -- last run of this LoadDate, so a second run of the same night gives
        -- the same percentage instead of adding the first run to it. The
        -- summary row of the night and the check step itself are left out,
        -- because their RowsRead would count the same rows a second time.
        ---------------------------------------------------------------------
        DECLARE @ReadTonight INT, @RejectedTonight INT, @RejectPercent DECIMAL(5,2);

        ;WITH LastRunOfStep AS (
            SELECT l.StepName, l.RowsRead, l.RowsRejected,
                   ROW_NUMBER() OVER (PARTITION BY l.StepName
                                      ORDER BY l.LogID DESC) AS RunNo
            FROM etl.LoadLog AS l
            WHERE l.LoadDate = @LoadDate
              AND l.RowsRejected IS NOT NULL      -- the steps that can reject
              AND l.StepName NOT IN (N'RunNightly', N'Checks')
        )
        SELECT @ReadTonight = ISNULL(SUM(RowsRead), 0),
               @RejectedTonight = ISNULL(SUM(RowsRejected), 0)
        FROM LastRunOfStep
        WHERE RunNo = 1;

        SET @RejectPercent = CASE WHEN ISNULL(@ReadTonight, 0) = 0 THEN 0
                                  ELSE 100.0 * @RejectedTonight / @ReadTonight END;

        IF @RejectPercent > 5.00
        BEGIN
            -- no per cent sign in the text: THROW reads it as a format
            -- placeholder and would deliver an empty message
            SET @Message = CONCAT(
                N'Check 4 failed for ', CONVERT(NVARCHAR(10), @LoadDate),
                N': ', @RejectedTonight, N' of ', @ReadTonight,
                N' rows read tonight were rejected (',
                CONVERT(NVARCHAR(10), @RejectPercent),
                N' per cent), which is more than the allowed 5 per cent.');
            THROW 50040, @Message, 1;
        END;

        ---------------------------------------------------------------------
        -- Check 5 (50050): our own check — the type 2 timelines are sound
        -- A dimension can look right in a row count and still be broken: two
        -- current versions of one customer, a gap between two versions or an
        -- overlap all make the "as it was" lookup of Step 2d return the wrong
        -- row or no row at all. Facts loaded on such a night would be wrong
        -- and nothing else here would notice, so the night stops instead.
        -- The special rows (-1, -2) are not part of a timeline and are skipped.
        ---------------------------------------------------------------------
        DECLARE @BrokenTimelines INT, @BrokenExample NVARCHAR(200);

        ;WITH Versions AS (
            SELECT N'dim.Customer' AS DimName, CustomerID AS BusinessKey,
                   ValidFrom, ValidTo, IsCurrent
            FROM dim.Customer WHERE CustomerID > 0
            UNION ALL
            SELECT N'dim.Restaurant', RestaurantID, ValidFrom, ValidTo, IsCurrent
            FROM dim.Restaurant WHERE RestaurantID > 0
            UNION ALL
            SELECT N'dim.Courier', CourierID, ValidFrom, ValidTo, IsCurrent
            FROM dim.Courier WHERE CourierID > 0
        ),
        Checked AS (
            SELECT v.DimName, v.BusinessKey, v.ValidFrom, v.ValidTo, v.IsCurrent,
                   LEAD(v.ValidFrom) OVER (PARTITION BY v.DimName, v.BusinessKey
                                           ORDER BY v.ValidFrom) AS NextValidFrom,
                   SUM(CONVERT(INT, v.IsCurrent)) OVER (PARTITION BY v.DimName,
                                                                     v.BusinessKey)
                       AS CurrentVersions
            FROM Versions AS v
        ),
        Broken AS (
            SELECT c.DimName, c.BusinessKey, c.ValidFrom, p.Problem
            FROM Checked AS c
            CROSS APPLY (VALUES
                (CASE WHEN c.CurrentVersions <> 1
                      THEN CONCAT(N'has ', c.CurrentVersions,
                                  N' current versions instead of 1') END),
                (CASE WHEN c.ValidTo < c.ValidFrom
                      THEN N'has a version that ends before it starts' END),
                (CASE WHEN c.NextValidFrom IS NOT NULL
                       AND c.NextValidFrom <> DATEADD(DAY, 1, c.ValidTo)
                      THEN N'has a gap or an overlap between two versions' END),
                (CASE WHEN c.NextValidFrom IS NULL AND c.ValidTo <> '99991231'
                      THEN N'does not end on 9999-12-31' END),
                (CASE WHEN c.NextValidFrom IS NULL AND c.IsCurrent = 0
                      THEN N'has no current version' END)
            ) AS p (Problem)
            WHERE p.Problem IS NOT NULL
        )
        SELECT @BrokenTimelines = COUNT(*),
               @BrokenExample = MIN(CONCAT(DimName, N' ', BusinessKey, N' ', Problem))
        FROM Broken;

        IF @BrokenTimelines > 0
        BEGIN
            SET @Message = CONCAT(
                N'Check 5 failed for ', CONVERT(NVARCHAR(10), @LoadDate),
                N': ', @BrokenTimelines,
                N' type 2 version(s) break the history timeline, for example ',
                @BrokenExample, N'.');
            THROW 50050, @Message, 1;
        END;

        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Succeeded',
            RowsRead = @RowsRead,
            RowsInserted = 0,
            RowsUpdated = 0,
            RowsRejected = 0
        WHERE LogID = @LogID;
    END TRY

    BEGIN CATCH
        -- read-only, so there is nothing to roll back; only the log is written
        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Failed',
            RowsRead = @RowsRead,
            ErrorMessage = ERROR_MESSAGE()
        WHERE LogID = @LogID;

        THROW;
    END CATCH;
END;
GO


/* ------------------------------------------------------------------------
   4a / 4b. etl.usp_RunNightly — one procedure for the whole night.

   Order: extract, then every dimension, then fact.OrderLine, then
   fact.OrderDelivery, then the checks. The dimensions all run before any
   fact, because the facts look up the version that was valid on the order
   date; fact.OrderDelivery runs after fact.OrderLine, because ItemCount and
   FoodAmount are summed from the lines.

   Each step is all-or-nothing in its own procedure: SET XACT_ABORT ON, one
   transaction and TRY/CATCH. This procedure deliberately opens NO outer
   transaction. One transaction over the whole night would roll back the
   etl.LoadLog and etl.RejectedRows rows of the failed night as well, so
   nobody could see where it stopped; and it would hold locks on the whole
   warehouse until 02:xx. A step that fails therefore rolls back only itself,
   the steps before it stay committed, and because every step loads only what
   is missing or changed, a re-run after the fix finishes the night.
   ------------------------------------------------------------------------ */
CREATE OR ALTER PROCEDURE etl.usp_RunNightly
    @LoadDate DATE = NULL        -- NULL = today, which is what the Agent job passes
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @LoadDate IS NULL
        SET @LoadDate = CAST(SYSDATETIME() AS DATE);

    DECLARE @LogID INT;
    DECLARE @StartedAt DATETIME2(0) = SYSDATETIME();
    DECLARE @Step NVARCHAR(50) = N'Start';
    DECLARE @LockResult INT;
    DECLARE @Message NVARCHAR(4000);

    -- two nights at once would both read the same staging tables, so a second
    -- run waits a minute and then gives up instead of corrupting the load
    EXEC @LockResult = sp_getapplock @Resource = N'GemoGoDW.RunNightly',
                                     @LockMode = N'Exclusive',
                                     @LockOwner = N'Session',
                                     @LockTimeout = 60000;

    IF @LockResult < 0
        THROW 50001, N'Another GemoGoDW nightly load is already running.', 1;

    -- the night's own log row, written outside any transaction so that a
    -- rollback inside a step cannot remove it
    INSERT INTO etl.LoadLog (LoadDate, StepName, StartedAt, Status)
    VALUES (@LoadDate, N'RunNightly', @StartedAt, N'Running');

    SET @LogID = SCOPE_IDENTITY();

    BEGIN TRY
        SET @Step = N'Extract';
        EXEC etl.usp_Extract @LoadDate = @LoadDate;

        SET @Step = N'dim.Customer';
        EXEC etl.usp_LoadDimCustomer @LoadDate = @LoadDate;

        SET @Step = N'dim.Restaurant';
        EXEC etl.usp_LoadDimRestaurant @LoadDate = @LoadDate;

        SET @Step = N'dim.MenuItem';
        EXEC etl.usp_LoadDimMenuItem @LoadDate = @LoadDate;

        SET @Step = N'dim.Courier';
        EXEC etl.usp_LoadDimCourier @LoadDate = @LoadDate;

        SET @Step = N'fact.OrderLine';
        EXEC etl.usp_LoadFactOrderLine @LoadDate = @LoadDate;

        SET @Step = N'fact.OrderDelivery';
        EXEC etl.usp_LoadFactOrderDelivery @LoadDate = @LoadDate;

        SET @Step = N'Checks';
        EXEC etl.usp_CheckLoad @LoadDate = @LoadDate;

        -- the summary row of the night: the totals of the steps of this run,
        -- which are exactly the log rows written after this one
        UPDATE l
        SET l.FinishedAt = SYSDATETIME(),
            l.Status = N'Succeeded',
            l.RowsRead = steps.RowsRead,
            l.RowsInserted = steps.RowsInserted,
            l.RowsUpdated = steps.RowsUpdated,
            l.RowsRejected = steps.RowsRejected
        FROM etl.LoadLog AS l
        CROSS APPLY (
            SELECT ISNULL(SUM(s.RowsRead), 0)     AS RowsRead,
                   ISNULL(SUM(s.RowsInserted), 0) AS RowsInserted,
                   ISNULL(SUM(s.RowsUpdated), 0)  AS RowsUpdated,
                   ISNULL(SUM(s.RowsRejected), 0) AS RowsRejected
            FROM etl.LoadLog AS s
            WHERE s.LogID > @LogID
              AND s.LoadDate = @LoadDate
        ) AS steps
        WHERE l.LogID = @LogID;

        EXEC sp_releaseapplock @Resource = N'GemoGoDW.RunNightly',
                               @LockOwner = N'Session';
    END TRY

    BEGIN CATCH
        -- the step that failed has already rolled itself back and written its
        -- own Failed row; here the night is closed and the error is re-thrown
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;

        SET @Message = CONCAT(N'Step ', @Step, N' failed: ', ERROR_MESSAGE());

        UPDATE etl.LoadLog
        SET FinishedAt = SYSDATETIME(),
            Status = N'Failed',
            ErrorMessage = @Message
        WHERE LogID = @LogID;

        IF APPLOCK_MODE('public', 'GemoGoDW.RunNightly', 'Session') <> 'NoLock'
            EXEC sp_releaseapplock @Resource = N'GemoGoDW.RunNightly',
                                   @LockOwner = N'Session';

        -- re-thrown, so SQL Server Agent sees the job step fail and retries it
        THROW;
    END CATCH;
END;
GO


/* ------------------------------------------------------------------------
   4d. The nightly job.

   Commented out, so that F5 does not need SQL Server Agent. Run the two
   blocks on a server where Agent and Database Mail are configured.

   Job 1  GemoGoDW nightly    — one step, EXEC etl.usp_RunNightly for today,
                                retried twice 10 minutes apart, daily at 02:00,
                                e-mail to the operator when the job fails.
   Job 2  GemoGoDW freshness  — daily at 07:00, fails when the last successful
                                night in etl.LoadLog is older than 26 hours
                                (Lecture N9, Habit 6). 26 hours, not 24, so a
                                night that started late or was retried twice
                                does not raise a false alarm.
   ------------------------------------------------------------------------ */

/*
USE msdb;
GO

-- the operator who is told when a night fails
IF NOT EXISTS (SELECT 1 FROM msdb.dbo.sysoperators WHERE name = N'GemoGo DWH operator')
    EXEC msdb.dbo.sp_add_operator
         @name = N'GemoGo DWH operator',
         @enabled = 1,
         @email_address = N'dwh-oncall@gemo.ge';
GO

-- ---------- Job 1: GemoGoDW nightly ----------
IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = N'GemoGoDW nightly')
    EXEC msdb.dbo.sp_delete_job @job_name = N'GemoGoDW nightly', @delete_unused_schedule = 1;
GO

EXEC msdb.dbo.sp_add_job
     @job_name = N'GemoGoDW nightly',
     @enabled = 1,
     @description = N'Loads the changes of the day from GemoGoDB into GemoGoDW.',
     @notify_level_eventlog = 2,            -- write to the event log on failure
     @notify_level_email = 2,               -- 2 = when the job fails
     @notify_email_operator_name = N'GemoGo DWH operator';

-- @LoadDate is left out, so the procedure loads today's export
EXEC msdb.dbo.sp_add_jobstep
     @job_name = N'GemoGoDW nightly',
     @step_name = N'Run the nightly pipeline',
     @subsystem = N'TSQL',
     @database_name = N'GemoGoDW',
     @command = N'EXEC GemoGoDW.etl.usp_RunNightly @LoadDate = NULL;',
     @retry_attempts = 2,                   -- two more tries after the first
     @retry_interval = 10,                  -- 10 minutes apart
     @on_success_action = 1,                -- quit reporting success
     @on_fail_action = 2;                   -- quit reporting failure

EXEC msdb.dbo.sp_add_schedule
     @schedule_name = N'GemoGoDW daily 02:00',
     @freq_type = 4,                        -- daily
     @freq_interval = 1,
     @active_start_time = 020000;           -- 02:00:00

EXEC msdb.dbo.sp_attach_schedule
     @job_name = N'GemoGoDW nightly',
     @schedule_name = N'GemoGoDW daily 02:00';

EXEC msdb.dbo.sp_add_jobserver
     @job_name = N'GemoGoDW nightly',
     @server_name = N'(LOCAL)';
GO

-- ---------- Job 2: GemoGoDW freshness ----------
IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = N'GemoGoDW freshness')
    EXEC msdb.dbo.sp_delete_job @job_name = N'GemoGoDW freshness', @delete_unused_schedule = 1;
GO

EXEC msdb.dbo.sp_add_job
     @job_name = N'GemoGoDW freshness',
     @enabled = 1,
     @description = N'Fails when the warehouse has not been loaded successfully for more than 26 hours.',
     @notify_level_eventlog = 2,
     @notify_level_email = 2,
     @notify_email_operator_name = N'GemoGo DWH operator';

EXEC msdb.dbo.sp_add_jobstep
     @job_name = N'GemoGoDW freshness',
     @step_name = N'Check the age of the last successful night',
     @subsystem = N'TSQL',
     @database_name = N'GemoGoDW',
     @command = N'
DECLARE @LastGoodNight DATETIME2(0);
DECLARE @Message NVARCHAR(200);

SELECT @LastGoodNight = MAX(FinishedAt)
FROM GemoGoDW.etl.LoadLog
WHERE StepName = N''RunNightly''
  AND Status = N''Succeeded'';

IF @LastGoodNight IS NULL
   OR DATEDIFF(HOUR, @LastGoodNight, SYSDATETIME()) > 26
BEGIN
    SET @Message = CONCAT(N''GemoGoDW is stale: the last successful night finished '',
                          ISNULL(CONVERT(NVARCHAR(30), @LastGoodNight, 120), N''never''),
                          N''.'');
    THROW 50090, @Message, 1;
END;',
     @retry_attempts = 0,
     @on_success_action = 1,
     @on_fail_action = 2;

EXEC msdb.dbo.sp_add_schedule
     @schedule_name = N'GemoGoDW daily 07:00',
     @freq_type = 4,
     @freq_interval = 1,
     @active_start_time = 070000;           -- 07:00:00

EXEC msdb.dbo.sp_attach_schedule
     @job_name = N'GemoGoDW freshness',
     @schedule_name = N'GemoGoDW daily 07:00';

EXEC msdb.dbo.sp_add_jobserver
     @job_name = N'GemoGoDW freshness',
     @server_name = N'(LOCAL)';
GO
*/
