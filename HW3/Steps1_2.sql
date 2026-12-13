
/*
   Group members:
      Lizi Makharadze
      Ana Maisuradze
      Andria Beridze
      Luka Akirtava
*/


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
