/* =====================================================================
   DATA ENGINEERING COURSE - PROJECT 2
   GemoGo: Designing a Data Warehouse for Food Delivery
   GemoGoDW: Step 4 (create the empty warehouse) and Step 5 (queries)

   Group members:
     Andria Beridze
     <teammate 2 - full name>
     <teammate 3 - full name>
     <teammate 4 - full name>
   ===================================================================== */

-- =====================================================================
-- STEP 4: CREATE THE EMPTY WAREHOUSE
-- =====================================================================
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

-- Filtered indexes need QUOTED_IDENTIFIER ON. SSMS already uses it;
-- it is set here so that the script also runs from sqlcmd.
SET QUOTED_IDENTIFIER ON;
GO

-- ---------------------------------------------------------------------
-- 4.1  Dimensions
-- ---------------------------------------------------------------------

-- dim.Date: the columns and data types of Lecture N6. One table, six roles:
-- OrderDate in fact.OrderLine; Placed, Accepted, PickedUp, Delivered and
-- Cancelled in fact.OrderDelivery.
CREATE TABLE dim.[Date] (
    DateKey     INT          NOT NULL,   -- yyyymmdd; -1 and -2 are the special rows
    FullDate    DATE         NULL,       -- NULL only in the special rows
    [Year]      SMALLINT     NOT NULL,
    Quarter     TINYINT      NOT NULL,
    [Month]     TINYINT      NOT NULL,
    MonthName   NVARCHAR(20) NOT NULL,
    DayOfWeek   NVARCHAR(20) NOT NULL,
    IsWeekend   BIT          NOT NULL,
    IsHoliday   BIT          NOT NULL,
    HolidayName NVARCHAR(50) NULL,       -- NULL = the day is not a holiday
    CONSTRAINT PK_Date PRIMARY KEY (DateKey),
    CONSTRAINT CK_Date_FullDate CHECK (FullDate IS NOT NULL OR DateKey < 0)
);

-- dim.Customer: type 2 for City, Region and Segment (Q3, Q9).
-- Name, e-mail and phone are not loaded.
CREATE TABLE dim.Customer (
    CustomerKey    INT IDENTITY(1,1) NOT NULL,   -- surrogate key, one per version
    CustomerID     INT          NOT NULL,        -- business key
    City           NVARCHAR(50) NOT NULL,        -- type 2
    Region         NVARCHAR(50) NOT NULL,        -- type 2
    Segment        NVARCHAR(10) NOT NULL,        -- type 2: Regular / VIP
    RegisteredDate DATE         NULL,            -- type 0; NULL only in the -1 row
    -- type 2 housekeeping
    ValidFrom      DATE         NOT NULL,
    ValidTo        DATE         NOT NULL DEFAULT '9999-12-31',
    IsCurrent      BIT          NOT NULL DEFAULT 1,
    CONSTRAINT PK_Customer PRIMARY KEY (CustomerKey),
    CONSTRAINT CK_Customer_RegisteredDate CHECK (RegisteredDate IS NOT NULL OR CustomerKey < 0),
    CONSTRAINT CK_Customer_Validity CHECK (ValidTo >= ValidFrom)
);

-- At most one current row per customer
CREATE UNIQUE INDEX UX_Customer_Current
    ON dim.Customer (CustomerID)
    WHERE IsCurrent = 1;

-- dim.Restaurant: type 2 because of CommissionRate, so that Q5 finds the
-- rate that was valid on the order date. The other attributes are type 1.
CREATE TABLE dim.Restaurant (
    RestaurantKey  INT IDENTITY(1,1) NOT NULL,   -- surrogate key, one per version
    RestaurantID   INT           NOT NULL,       -- business key
    RestaurantName NVARCHAR(100) NOT NULL,       -- type 1
    CuisineType    NVARCHAR(30)  NOT NULL,       -- type 1
    City           NVARCHAR(50)  NOT NULL,       -- type 1
    Region         NVARCHAR(50)  NOT NULL,       -- type 1
    CommissionRate DECIMAL(4,3)  NOT NULL,       -- type 2; 0.150 = 15% of food sales
    IsActive       BIT           NOT NULL,       -- type 1
    JoinedDate     DATE          NULL,           -- type 0; NULL only in the -1 row
    -- type 2 housekeeping
    ValidFrom      DATE          NOT NULL,
    ValidTo        DATE          NOT NULL DEFAULT '9999-12-31',
    IsCurrent      BIT           NOT NULL DEFAULT 1,
    CONSTRAINT PK_Restaurant PRIMARY KEY (RestaurantKey),
    CONSTRAINT CK_Restaurant_JoinedDate CHECK (JoinedDate IS NOT NULL OR RestaurantKey < 0),
    CONSTRAINT CK_Restaurant_Validity CHECK (ValidTo >= ValidFrom)
);

-- At most one current row per restaurant
CREATE UNIQUE INDEX UX_Restaurant_Current
    ON dim.Restaurant (RestaurantID)
    WHERE IsCurrent = 1;

-- dim.MenuItem: type 1, one row per menu item (no versions). CurrentPrice is
-- today's menu price; the price at the moment of the sale is kept in
-- fact.OrderLine.UnitPrice.
CREATE TABLE dim.MenuItem (
    MenuItemKey  INT IDENTITY(1,1) NOT NULL,     -- surrogate key
    MenuItemID   INT           NOT NULL,         -- business key
    RestaurantID INT           NOT NULL,         -- type 0; source ID of the item's restaurant
    ItemName     NVARCHAR(100) NOT NULL,         -- type 1
    Category     NVARCHAR(30)  NOT NULL,         -- type 1
    CurrentPrice DECIMAL(10,2) NOT NULL,         -- type 1
    IsAvailable  BIT           NOT NULL,         -- type 1
    CONSTRAINT PK_MenuItem PRIMARY KEY (MenuItemKey),
    CONSTRAINT UQ_MenuItem_MenuItemID UNIQUE (MenuItemID)
);

-- dim.Courier: type 2 for VehicleType (Q4). No courier name is loaded.
CREATE TABLE dim.Courier (
    CourierKey  INT IDENTITY(1,1) NOT NULL,      -- surrogate key, one per version
    CourierID   INT          NOT NULL,           -- business key
    VehicleType NVARCHAR(10) NOT NULL,           -- type 2: Bike / Scooter / Car
    City        NVARCHAR(50) NOT NULL,           -- type 1
    HiredDate   DATE         NULL,               -- type 0; NULL only in the -1 and -2 rows
    -- type 2 housekeeping
    ValidFrom   DATE         NOT NULL,
    ValidTo     DATE         NOT NULL DEFAULT '9999-12-31',
    IsCurrent   BIT          NOT NULL DEFAULT 1,
    CONSTRAINT PK_Courier PRIMARY KEY (CourierKey),
    CONSTRAINT CK_Courier_HiredDate CHECK (HiredDate IS NOT NULL OR CourierKey < 0),
    CONSTRAINT CK_Courier_Validity CHECK (ValidTo >= ValidFrom)
);

-- At most one current row per courier
CREATE UNIQUE INDEX UX_Courier_Current
    ON dim.Courier (CourierID)
    WHERE IsCurrent = 1;

-- dim.OrderFlags: junk dimension, one row per combination of the three flags.
-- The flags are NVARCHAR(10) so that the -1 row can say 'Unknown'.
CREATE TABLE dim.OrderFlags (
    OrderFlagsKey INT          NOT NULL,         -- fixed values 1, 2, 3, ...; -1 = Unknown
    PaymentMethod NVARCHAR(10) NOT NULL,         -- Card / Cash
    HasPromo      NVARCHAR(10) NOT NULL,         -- Yes / No
    IsScheduled   NVARCHAR(10) NOT NULL,         -- Yes / No
    CONSTRAINT PK_OrderFlags PRIMARY KEY (OrderFlagsKey),
    CONSTRAINT UQ_OrderFlags_Combination UNIQUE (PaymentMethod, HasPromo, IsScheduled)
);
GO

-- ---------------------------------------------------------------------
-- 4.2  Facts
-- ---------------------------------------------------------------------

-- fact.OrderLine: transaction fact. Grain: one menu item on one order
-- (one row of dbo.OrderItems).
CREATE TABLE fact.OrderLine (
    OrderID        INT           NOT NULL,       -- degenerate dimension
    LineNumber     TINYINT       NOT NULL,       -- degenerate dimension
    OrderDateKey   INT           NOT NULL,       -- date of PlacedAt
    CustomerKey    INT           NOT NULL,       -- customer version valid on the order date
    RestaurantKey  INT           NOT NULL,       -- restaurant version valid on the order date
    MenuItemKey    INT           NOT NULL,
    OrderFlagsKey  INT           NOT NULL,
    Quantity       INT           NOT NULL,       -- additive
    UnitPrice      DECIMAL(10,2) NOT NULL,       -- non-additive: price at the moment of the sale
    GrossAmount    DECIMAL(10,2) NOT NULL,       -- additive: Quantity x UnitPrice
    DiscountAmount DECIMAL(10,2) NOT NULL,       -- additive
    NetAmount      DECIMAL(10,2) NOT NULL,       -- additive: GrossAmount - DiscountAmount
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

-- fact.OrderDelivery: accumulating snapshot. Grain: one order. The row is
-- updated as the order moves from Placed to Delivered or Cancelled.
-- A stage date that has not happened yet is -1; one that can never happen is -2.
CREATE TABLE fact.OrderDelivery (
    OrderID          INT           NOT NULL,     -- degenerate dimension
    PlacedDateKey    INT           NOT NULL,     -- role: Placed
    AcceptedDateKey  INT           NOT NULL,     -- role: Accepted
    PickedUpDateKey  INT           NOT NULL,     -- role: PickedUp
    DeliveredDateKey INT           NOT NULL,     -- role: Delivered
    CancelledDateKey INT           NOT NULL,     -- role: Cancelled
    CustomerKey      INT           NOT NULL,
    RestaurantKey    INT           NOT NULL,
    CourierKey       INT           NOT NULL,     -- -1 = no courier yet, -2 = never one
    OrderFlagsKey    INT           NOT NULL,
    OrderStatus      NVARCHAR(12)  NOT NULL,     -- degenerate dimension
    ItemCount        INT           NOT NULL,     -- additive
    FoodAmount       DECIMAL(10,2) NOT NULL,     -- additive: sum of NetAmount of the order's lines
    DeliveryFee      DECIMAL(10,2) NOT NULL,     -- additive
    TipAmount        DECIMAL(10,2) NOT NULL,     -- additive
    MinutesToAccept  INT           NULL,         -- NULL until the stage has happened
    MinutesToPickUp  INT           NULL,         -- NULL until the stage has happened
    MinutesToDeliver INT           NULL,         -- PlacedAt to DeliveredAt; NULL until delivered
    RestaurantStars  INT           NULL,         -- NULL = the customer has not rated the order
    CourierStars     INT           NULL,         -- NULL = the customer has not rated the courier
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

-- ---------------------------------------------------------------------
-- 4.3  dim.Date: every day from 2025-01-01 to 2027-12-31
-- ---------------------------------------------------------------------

-- One set-based INSERT ... SELECT over a number table 0 .. 1094 (1095 days).
-- 1 January 1900 was a Monday, so WeekdayNo is 0 on Mondays and 5 or 6 on
-- weekends. The names come from fixed lists. Nothing here depends on the
-- language or DATEFIRST setting of the server.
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

-- Special rows: numbers 0, FullDate NULL.
--   -1 = Unknown: we should know the date but do not, or the stage has not
--        happened yet (DeliveredDateKey of order 5028, which is on its way).
--   -2 = Not applicable: the date can never exist for this row
--        (DeliveredDateKey of order 5009, which was cancelled).
-- dim.Date therefore has 1095 days + 2 special rows = 1097 rows.
INSERT INTO dim.[Date] (DateKey, FullDate, [Year], Quarter, [Month], MonthName,
                        DayOfWeek, IsWeekend, IsHoliday, HolidayName)
VALUES (-1, NULL, 0, 0, 0, N'Unknown', N'Unknown', 0, 0, N'Unknown');

INSERT INTO dim.[Date] (DateKey, FullDate, [Year], Quarter, [Month], MonthName,
                        DayOfWeek, IsWeekend, IsHoliday, HolidayName)
VALUES (-2, NULL, 0, 0, 0, N'N/A', N'N/A', 0, 0, N'N/A');

-- Public holidays of Georgia, 2026 (the other years stay 0)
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

-- ---------------------------------------------------------------------
-- 4.4  dim.OrderFlags: every combination, 2 x 2 x 2 = 8 rows
-- ---------------------------------------------------------------------

-- Keys 1 to 8 in the order of Lecture N6: 1 = Card / No / No ... 8 = Cash / Yes / Yes
INSERT INTO dim.OrderFlags (OrderFlagsKey, PaymentMethod, HasPromo, IsScheduled)
SELECT ROW_NUMBER() OVER (ORDER BY p.SortNo, h.SortNo, s.SortNo),
       p.PaymentMethod,
       h.HasPromo,
       s.IsScheduled
FROM       (VALUES (1, N'Card'), (2, N'Cash')) AS p (SortNo, PaymentMethod)
CROSS JOIN (VALUES (1, N'No'),   (2, N'Yes'))  AS h (SortNo, HasPromo)
CROSS JOIN (VALUES (1, N'No'),   (2, N'Yes'))  AS s (SortNo, IsScheduled);

-- Special row: -1 = Unknown
INSERT INTO dim.OrderFlags (OrderFlagsKey, PaymentMethod, HasPromo, IsScheduled)
VALUES (-1, N'Unknown', N'Unknown', N'Unknown');
GO

-- ---------------------------------------------------------------------
-- 4.5  Special rows of the IDENTITY dimensions (as in Lab 7)
-- ---------------------------------------------------------------------
-- The fixed keys need IDENTITY_INSERT. DBCC CHECKIDENT then resets the
-- counter, so that the first key generated in Project 3 is 1.
-- The date attributes of the special rows are NULL, as BirthDate in Lab 7.

-- dim.Customer: -1 = Unknown (an order whose customer is not in the dimension)
SET IDENTITY_INSERT dim.Customer ON;
INSERT INTO dim.Customer (CustomerKey, CustomerID, City, Region, Segment, RegisteredDate,
                          ValidFrom, ValidTo, IsCurrent)
VALUES (-1, -1, N'Unknown', N'Unknown', N'Unknown', NULL, '1900-01-01', '9999-12-31', 1);
SET IDENTITY_INSERT dim.Customer OFF;
DBCC CHECKIDENT ('dim.Customer', RESEED, 0);

-- dim.Restaurant: -1 = Unknown
SET IDENTITY_INSERT dim.Restaurant ON;
INSERT INTO dim.Restaurant (RestaurantKey, RestaurantID, RestaurantName, CuisineType, City, Region,
                            CommissionRate, IsActive, JoinedDate, ValidFrom, ValidTo, IsCurrent)
VALUES (-1, -1, N'Unknown', N'Unknown', N'Unknown', N'Unknown',
        0, 0, NULL, '1900-01-01', '9999-12-31', 1);
SET IDENTITY_INSERT dim.Restaurant OFF;
DBCC CHECKIDENT ('dim.Restaurant', RESEED, 0);

-- dim.MenuItem: -1 = Unknown
SET IDENTITY_INSERT dim.MenuItem ON;
INSERT INTO dim.MenuItem (MenuItemKey, MenuItemID, RestaurantID, ItemName, Category,
                          CurrentPrice, IsAvailable)
VALUES (-1, -1, -1, N'Unknown', N'Unknown', 0, 0);
SET IDENTITY_INSERT dim.MenuItem OFF;
DBCC CHECKIDENT ('dim.MenuItem', RESEED, 0);

-- dim.Courier:
--   -1 = Unknown: a courier will come but is not known yet
--        (order 5030: placed, not yet accepted)
--   -2 = Not applicable: there will never be a courier
--        (order 5005: cancelled before a courier was assigned)
SET IDENTITY_INSERT dim.Courier ON;
INSERT INTO dim.Courier (CourierKey, CourierID, VehicleType, City, HiredDate,
                         ValidFrom, ValidTo, IsCurrent)
VALUES (-1, -1, N'Unknown', N'Unknown', NULL, '1900-01-01', '9999-12-31', 1),
       (-2, -2, N'N/A',     N'N/A',     NULL, '1900-01-01', '9999-12-31', 1);
SET IDENTITY_INSERT dim.Courier OFF;
DBCC CHECKIDENT ('dim.Courier', RESEED, 0);
GO

-- No other data is loaded here: Project 3 loads the rest.

-- =====================================================================
-- STEP 5: QUERIES
-- =====================================================================
-- Q3, Q4, Q6, Q8 and one query of our choice go here.
