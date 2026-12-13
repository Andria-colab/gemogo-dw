/*
   Group members:
      Lizi Makharadze
      Ana Maisuradze
      Andria Beridze
      Luka Akirtava
*/

-- STEP 4: CREATE THE EMPTY WAREHOUSE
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
-- RESEED 0 so that the first key generated in Project 3 is 1.

-- dim.Customer: -1 = Unknown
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
DBCC CHECKIDENT ('dim.Courier', RESEED, 0);
GO

-- No other data: Project 3 loads the rest.

-- STEP 5: QUERIES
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
