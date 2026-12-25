-- group members: Lizi Makharadze, Ana Maisuradze, Andria Beridze, Luka Akirtava
-- GemoGo Project 4

-- SETUP
-- the database, the schemas and the given tables of Appendix A
use master;
go

if db_id(N'GemoGoLake') is null
begin
    create database GemoGoLake;
end;
go

use GemoGoLake;
go

-- create the schemas only when they are missing
if schema_id(N'bronze') is null exec(N'create schema bronze');
if schema_id(N'silver') is null exec(N'create schema silver');
if schema_id(N'gold') is null exec(N'create schema gold');
if schema_id(N'ref') is null exec(N'create schema ref');
if schema_id(N'ops') is null exec(N'create schema ops');
go

-- step 1: create the bronze table if it does not exist
if object_id(N'bronze.CourierEvents', N'U') is null
begin
    create table bronze.CourierEvents (
        LoadID int identity(1,1) primary key,
        RawJson nvarchar(max) not null,
        SourceFile nvarchar(100) not null,
        IngestedAt datetime2(0) not null
    );
end;
go

-- create the operational tables if they do not exist
if object_id(N'ops.RunLog', N'U') is null
begin
    create table ops.RunLog (
        RunID int identity(1,1) primary key,
        SourceFile nvarchar(100) not null,
        StartedAt datetime2(0) not null default sysdatetime(),
        FinishedAt datetime2(0) null,
        Status nvarchar(10) not null,
        LinesRead int null,
        SilverInserted int null,
        SilverUpdated int null,
        SilverDeleted int null,
        DuplicatesIgnored int null,
        Quarantined int null,
        GoldOrders int null,
        DailyInserted int null,
        DailyUpdated int null,
        DailyDeleted int null,
        ErrorMessage nvarchar(4000) null
    );
end;
go

if object_id(N'ops.Checkpoints', N'U') is null
begin
    create table ops.Checkpoints (
        Name nvarchar(50) primary key,
        TakenAtUtc datetime2 not null default sysutcdatetime()
    );
end;
go

-- STEP 1
-- step 1a: block updates and deletes; inserts remain allowed
create or alter trigger bronze.trg_CourierEvents_AppendOnly
on bronze.CourierEvents
after update, delete
as
begin
    ;throw 50001,
        'bronze.CourierEvents is append-only. UPDATE and DELETE are not allowed.',
        1;
end;
go

-- step 1b: profiling of the raw files
-- count lines by source file and app version
select
    SourceFile,
    json_value(RawJson, '$.app') as AppVersion,
    count(*) as Lines
from bronze.CourierEvents
group by SourceFile, json_value(RawJson, '$.app')
order by SourceFile, AppVersion;
go

-- list JSON keys and their JSON types for each app version
select distinct
    json_value(B.RawJson, '$.app') as AppVersion,
    J.[key] as JsonKey,
    J.[type] as JsonType
from bronze.CourierEvents as B
cross apply openjson(B.RawJson) as J
order by AppVersion, JsonKey;
go

-- show the location JSON type explicitly
select distinct
    json_value(B.RawJson, '$.app') as AppVersion,
    J.[type] as LocationJsonType
from bronze.CourierEvents as B
cross apply openjson(B.RawJson) as J
where J.[key] = N'location'
order by AppVersion;
go

-- list event names by app version
select
    json_value(RawJson, '$.app') as AppVersion,
    json_value(RawJson, '$.event') as EventName,
    count(*) as Occurrences
from bronze.CourierEvents
group by
    json_value(RawJson, '$.app'),
    json_value(RawJson, '$.event')
order by AppVersion, EventName;
go

-- find repeated event_id values
select
    D.EventID,
    D.LoadID,
    D.SourceFile
from (
    select
        json_value(RawJson, '$.event_id') as EventID,
        LoadID,
        SourceFile,
        count(*) over (
            partition by json_value(RawJson, '$.event_id')
        ) as Occurrences
    from bronze.CourierEvents
    where json_value(RawJson, '$.event_id') is not null
) as D
where D.Occurrences > 1
order by D.EventID, D.LoadID;
go

-- find rows with a missing event_id
select
    LoadID,
    SourceFile,
    RawJson
from bronze.CourierEvents
where json_value(RawJson, '$.event_id') is null
order by LoadID;
go

-- find courier_id values that do not match GemoGoDB
select
    B.LoadID,
    B.SourceFile,
    J.courier_id
from bronze.CourierEvents as B
cross apply openjson(B.RawJson)
    with (courier_id nvarchar(20) '$.courier_id') as J
where J.courier_id is not null
  and not exists (
      select 1
      from GemoGoDB.dbo.Couriers as C
      where C.CourierID = try_convert(int, J.courier_id)
  )
order by B.LoadID;
go

-- find order_id values that do not match GemoGoDB
select
    B.LoadID,
    B.SourceFile,
    J.order_id
from bronze.CourierEvents as B
cross apply openjson(B.RawJson)
    with (order_id nvarchar(20) '$.order_id') as J
where J.order_id is not null
  and not exists (
      select 1
      from GemoGoDB.dbo.Orders as O
      where O.OrderID = try_convert(int, J.order_id)
  )
order by B.LoadID;
go

-- find timestamps that cannot be parsed
select
    LoadID,
    SourceFile,
    json_value(RawJson, '$.app') as AppVersion,
    json_value(RawJson, '$.ts') as TimestampValue
from bronze.CourierEvents
where
    case
        when json_value(RawJson, '$.app') like N'3.%'
            then try_convert(
                datetime2(0),
                json_value(RawJson, '$.ts'),
                103
            )
        when json_value(RawJson, '$.app') like N'4.%'
            then try_convert(
                datetime2(0),
                try_convert(
                    datetimeoffset(0),
                    json_value(RawJson, '$.ts'),
                    127
                )
            )
    end is null
order by LoadID;
go
-- STEP 2
-- step 2a: map every event name of both app versions to its standard name
if object_id(N'ref.EventNameMap', N'U') is null
begin
    create table ref.EventNameMap (
        AppName nvarchar(30) not null primary key,
        StandardName nvarchar(30) not null
    );
end;
go

-- insert only the missing names, so the script can run again
insert ref.EventNameMap (AppName, StandardName)
select V.AppName, V.StandardName
from (values
    (N'assigned',           N'assigned'),
    (N'arrived_restaurant', N'arrived_restaurant'),
    (N'picked_up',          N'picked_up'),
    (N'arrived_customer',   N'arrived_customer'),
    (N'delivered',          N'delivered'),
    (N'cancelled',          N'cancelled'),
    (N'arrived_rest',       N'arrived_restaurant'),  -- app 3.x
    (N'pickup',             N'picked_up'),           -- app 3.x
    (N'arrived_client',     N'arrived_customer')     -- app 3.x
) as V (AppName, StandardName)
where not exists (
    select 1
    from ref.EventNameMap as M
    where M.AppName = V.AppName
);
go

-- create the silver tables if they do not exist
if object_id(N'silver.CourierEvents', N'U') is null
begin
    create table silver.CourierEvents (
        EventID nvarchar(20) not null primary key,
        OrderID int not null,
        CourierID int not null,
        EventType nvarchar(30) not null,
        EventTime datetime2(0) not null,      -- Tbilisi local time
        Lat decimal(9,6) null,
        Lon decimal(9,6) null,
        AppVersion nvarchar(10) null,
        BatteryPct int null,
        SourceFile nvarchar(100) not null,    -- the file that owns the event
        LoadID int not null                   -- the bronze line it came from
    );
end;
go

if object_id(N'silver.Quarantine', N'U') is null
begin
    create table silver.Quarantine (
        QuarantineID int identity(1,1) primary key,
        LoadID int not null,
        SourceFile nvarchar(100) not null,
        RawJson nvarchar(max) not null,
        Reason nvarchar(50) not null,
        QuarantinedAt datetime2(0) not null default sysdatetime()
    );
end;
go

-- step 2b: one parsed row for each bronze line
-- a value that cannot be converted becomes null, so a bad line never stops the load
create or alter view silver.vw_CourierEventsParsed
as
select
    B.LoadID,
    B.SourceFile,
    B.IngestedAt,
    B.RawJson,
    cast(R.EventID as nvarchar(20)) as EventID,
    try_convert(int, R.OrderID) as OrderID,
    try_convert(int, R.CourierID) as CourierID,
    M.StandardName as EventType,
    case
        -- app 3.x: already Tbilisi time, dd/mm/yyyy hh:mm
        when R.App like N'3.%'
            then try_convert(datetime2(0), R.Ts, 103)
        -- app 4.x: UTC, converted to Tbilisi time (UTC+4)
        when R.App like N'4.%'
            then cast(
                try_convert(datetimeoffset(0), R.Ts, 127)
                    at time zone 'Georgian Standard Time'
                as datetime2(0)
            )
    end as EventTime,
    -- app 4.x sends an object, app 3.x sends the text "lat,lon"
    coalesce(
        try_convert(decimal(9,6), R.LatValue),
        try_convert(decimal(9,6), left(R.LocationText, P.CommaPos - 1))
    ) as Lat,
    coalesce(
        try_convert(decimal(9,6), R.LonValue),
        try_convert(decimal(9,6), substring(R.LocationText, P.CommaPos + 1, 50))
    ) as Lon,
    cast(R.App as nvarchar(10)) as AppVersion,
    try_convert(int, R.Battery) as BatteryPct
from bronze.CourierEvents as B
-- a line that is not valid JSON is read as an empty object
cross apply (
    select case when isjson(B.RawJson) = 1 then B.RawJson else N'{}' end as Doc
) as D
cross apply (
    select
        nullif(ltrim(rtrim(json_value(D.Doc, '$.event_id'))), N'') as EventID,
        json_value(D.Doc, '$.order_id') as OrderID,
        json_value(D.Doc, '$.courier_id') as CourierID,
        json_value(D.Doc, '$.event') as EventName,
        json_value(D.Doc, '$.ts') as Ts,
        json_value(D.Doc, '$.app') as App,
        json_value(D.Doc, '$.location') as LocationText,   -- null when it is an object
        json_value(D.Doc, '$.location.lat') as LatValue,   -- null when it is a text
        json_value(D.Doc, '$.location.lon') as LonValue,
        json_value(D.Doc, '$.battery_pct') as Battery
) as R
-- null when there is no comma, so Lat and Lon become null too
cross apply (
    select nullif(charindex(N',', R.LocationText), 0) as CommaPos
) as P
left join ref.EventNameMap as M
    on M.AppName = R.EventName;
go

-- steps 2c and 2d: check, quarantine and load one file
-- the output parameters are optional; ops.usp_RunNight (step 5) will use them
create or alter procedure silver.usp_LoadFile
    @File nvarchar(100),
    @LinesRead int = null output,
    @Inserted int = null output,
    @Updated int = null output,
    @Deleted int = null output,
    @DuplicatesIgnored int = null output,
    @Quarantined int = null output
as
begin
    set nocount on;
    set xact_abort on;

    declare @Changes table (MergeAction nvarchar(10) not null);

    -- step 2c: parse the file once and keep the first reason that applies
    select
        V.LoadID, V.SourceFile, V.RawJson,
        V.EventID, V.OrderID, V.CourierID, V.EventType, V.EventTime,
        V.Lat, V.Lon, V.AppVersion, V.BatteryPct,
        case
            when V.EventID is null then N'event_id missing'
            when V.EventTime is null then N'ts cannot be parsed'
            when V.EventType is null then N'event name unknown'
            when not exists (
                select 1 from GemoGoDB.dbo.Couriers as C
                where C.CourierID = V.CourierID
            ) then N'courier unknown'
            when not exists (
                select 1 from GemoGoDB.dbo.Orders as O
                where O.OrderID = V.OrderID
            ) then N'order unknown'
        end as Reason
    into #Lines
    from silver.vw_CourierEventsParsed as V
    where V.SourceFile = @File;

    set @LinesRead = @@rowcount;

    -- step 2d: inside the file, the first valid line of an EventID wins
    select
        N.LoadID, N.SourceFile,
        N.EventID, N.OrderID, N.CourierID, N.EventType, N.EventTime,
        N.Lat, N.Lon, N.AppVersion, N.BatteryPct
    into #Winners
    from (
        select
            L.*,
            row_number() over (partition by L.EventID order by L.LoadID) as LineNumber
        from #Lines as L
        where L.Reason is null
    ) as N
    where N.LineNumber = 1;

    begin transaction;

    -- the quarantine rows of this file are written again on every run
    delete from silver.Quarantine
    where SourceFile = @File;

    insert silver.Quarantine (LoadID, SourceFile, RawJson, Reason)
    select LoadID, SourceFile, RawJson, Reason
    from #Lines
    where Reason is not null
    order by LoadID;

    set @Quarantined = @@rowcount;

    -- an event owned by another file matches by EventID but fails the
    -- SourceFile test, so nothing happens to it
    merge silver.CourierEvents with (holdlock) as T
    using #Winners as S
        on T.EventID = S.EventID
    when matched
        and T.SourceFile = @File
        and exists (
            select S.OrderID, S.CourierID, S.EventType, S.EventTime,
                   S.Lat, S.Lon, S.AppVersion, S.BatteryPct, S.LoadID
            except
            select T.OrderID, T.CourierID, T.EventType, T.EventTime,
                   T.Lat, T.Lon, T.AppVersion, T.BatteryPct, T.LoadID
        )
        then update set
            OrderID = S.OrderID,
            CourierID = S.CourierID,
            EventType = S.EventType,
            EventTime = S.EventTime,
            Lat = S.Lat,
            Lon = S.Lon,
            AppVersion = S.AppVersion,
            BatteryPct = S.BatteryPct,
            LoadID = S.LoadID
    when not matched by target
        then insert (EventID, OrderID, CourierID, EventType, EventTime,
                     Lat, Lon, AppVersion, BatteryPct, SourceFile, LoadID)
        values (S.EventID, S.OrderID, S.CourierID, S.EventType, S.EventTime,
                S.Lat, S.Lon, S.AppVersion, S.BatteryPct, S.SourceFile, S.LoadID)
    when not matched by source
        and T.SourceFile = @File
        then delete
    output $action into @Changes (MergeAction);

    select
        @Inserted = count(case when MergeAction = N'INSERT' then 1 end),
        @Updated = count(case when MergeAction = N'UPDATE' then 1 end),
        @Deleted = count(case when MergeAction = N'DELETE' then 1 end)
    from @Changes;

    -- valid lines that own no silver row: repeated in this file,
    -- or already brought by another file
    select @DuplicatesIgnored = count(*)
    from #Lines as L
    where L.Reason is null
      and not exists (
          select 1
          from silver.CourierEvents as E
          where E.SourceFile = @File
            and E.LoadID = L.LoadID
      );

    commit transaction;
end;
go

-- STEP 3
-- step 3a: one row per order that has at least one event in silver
if object_id(N'gold.DeliveryStages', N'U') is null
begin
    create table gold.DeliveryStages (
        OrderID int not null primary key,
        CourierID int null,                   -- courier of the assigned event
        CourierName nvarchar(100) null,       -- from GemoGoDB.dbo.Couriers
        City nvarchar(50) null,               -- from GemoGoDB.dbo.Cities
        OrderDate date null,                  -- date of AssignedAt
        AssignedAt datetime2(0) null,         -- all times in Tbilisi time
        ArrivedRestaurantAt datetime2(0) null,
        PickedUpAt datetime2(0) null,
        ArrivedCustomerAt datetime2(0) null,
        DeliveredAt datetime2(0) null,
        CancelledAt datetime2(0) null,
        MinToRestaurant int null,             -- AssignedAt -> ArrivedRestaurantAt
        MinWaiting int null,                  -- ArrivedRestaurantAt -> PickedUpAt
        MinToCustomer int null,               -- PickedUpAt -> ArrivedCustomerAt
        MinHandover int null,                 -- ArrivedCustomerAt -> DeliveredAt
        MinTotal int null,                    -- AssignedAt -> DeliveredAt
        Status nvarchar(12) not null          -- Delivered / Cancelled / InProgress
    );
end;
go

-- step 3b: one row per day and courier, system-versioned for step 4
if object_id(N'gold.CourierDaily', N'U') is null
begin
    create table gold.CourierDaily (
        OrderDate date not null,
        CourierID int not null,
        CourierName nvarchar(100) null,
        City nvarchar(50) null,
        Orders int not null,
        Delivered int not null,
        Cancelled int not null,
        InProgress int not null,
        AvgWaitingMin decimal(5,1) null,      -- delivered orders only
        AvgTotalMin decimal(5,1) null,        -- delivered orders only
        ValidFrom datetime2 generated always as row start not null,
        ValidTo datetime2 generated always as row end not null,
        period for system_time (ValidFrom, ValidTo),
        constraint PK_CourierDaily primary key (OrderDate, CourierID)
    )
    with (system_versioning = on (history_table = gold.CourierDailyHistory));
end;
go

-- steps 3a and 3b: build gold for the orders of one file
-- the output parameters are optional; ops.usp_RunNight (step 5) will use them
create or alter procedure gold.usp_Build
    @File nvarchar(100),
    @GoldOrders int = null output,
    @DailyInserted int = null output,
    @DailyUpdated int = null output,
    @DailyDeleted int = null output
as
begin
    set nocount on;
    set xact_abort on;

    declare @Changes table (MergeAction nvarchar(10) not null);
    declare @OldDates table (OrderDate date null);
    declare @Days table (OrderDate date not null primary key);

    -- the orders that have valid lines in tonight's file: every line of the
    -- file that silver did not quarantine, also the lines ignored as
    -- duplicates (their event is already in silver, owned by another file)
    select distinct V.OrderID
    into #BuildOrders
    from silver.vw_CourierEventsParsed as V
    where V.SourceFile = @File
      and V.OrderID is not null
      and not exists (
          select 1
          from silver.Quarantine as Q
          where Q.LoadID = V.LoadID
      );

    begin transaction;

    -- step 3a: one row per order, from its silver events of every file
    -- if an event type appears twice, the earliest event wins
    select
        P.OrderID,
        A.CourierID,
        C.FullName as CourierName,
        CI.Name as City,
        cast(P.AssignedAt as date) as OrderDate,
        P.AssignedAt,
        P.ArrivedRestaurantAt,
        P.PickedUpAt,
        P.ArrivedCustomerAt,
        P.DeliveredAt,
        P.CancelledAt,
        -- a missing time gives null minutes
        datediff(minute, P.AssignedAt, P.ArrivedRestaurantAt) as MinToRestaurant,
        datediff(minute, P.ArrivedRestaurantAt, P.PickedUpAt) as MinWaiting,
        datediff(minute, P.PickedUpAt, P.ArrivedCustomerAt) as MinToCustomer,
        datediff(minute, P.ArrivedCustomerAt, P.DeliveredAt) as MinHandover,
        datediff(minute, P.AssignedAt, P.DeliveredAt) as MinTotal,
        case
            when P.DeliveredAt is not null then N'Delivered'
            when P.CancelledAt is not null then N'Cancelled'
            else N'InProgress'
        end as Status
    into #BuildStages
    from (
        select
            E.OrderID,
            min(case when E.EventType = N'assigned' then E.EventTime end) as AssignedAt,
            min(case when E.EventType = N'arrived_restaurant' then E.EventTime end) as ArrivedRestaurantAt,
            min(case when E.EventType = N'picked_up' then E.EventTime end) as PickedUpAt,
            min(case when E.EventType = N'arrived_customer' then E.EventTime end) as ArrivedCustomerAt,
            min(case when E.EventType = N'delivered' then E.EventTime end) as DeliveredAt,
            min(case when E.EventType = N'cancelled' then E.EventTime end) as CancelledAt
        from silver.CourierEvents as E
        where E.OrderID in (select O.OrderID from #BuildOrders as O)
        group by E.OrderID
    ) as P
    -- the courier of the (earliest) assigned event
    outer apply (
        select top (1) E.CourierID
        from silver.CourierEvents as E
        where E.OrderID = P.OrderID
          and E.EventType = N'assigned'
        order by E.EventTime, E.EventID
    ) as A
    left join GemoGoDB.dbo.Couriers as C
        on C.CourierID = A.CourierID
    left join GemoGoDB.dbo.Cities as CI
        on CI.CityID = C.CityID;

    -- rebuild only tonight's orders: delete them and insert them again
    -- the old dates are kept, because they are affected days too
    delete from gold.DeliveryStages
    output deleted.OrderDate into @OldDates (OrderDate)
    where OrderID in (select O.OrderID from #BuildOrders as O);

    insert gold.DeliveryStages (
        OrderID, CourierID, CourierName, City, OrderDate,
        AssignedAt, ArrivedRestaurantAt, PickedUpAt, ArrivedCustomerAt,
        DeliveredAt, CancelledAt,
        MinToRestaurant, MinWaiting, MinToCustomer, MinHandover, MinTotal,
        Status)
    select
        OrderID, CourierID, CourierName, City, OrderDate,
        AssignedAt, ArrivedRestaurantAt, PickedUpAt, ArrivedCustomerAt,
        DeliveredAt, CancelledAt,
        MinToRestaurant, MinWaiting, MinToCustomer, MinHandover, MinTotal,
        Status
    from #BuildStages;

    set @GoldOrders = @@rowcount;

    -- step 3b: the affected days are the dates of the orders rebuilt tonight;
    -- a late event can belong to an older day, so that day is recomputed too
    insert @Days (OrderDate)
    select OrderDate from @OldDates where OrderDate is not null
    union
    select OrderDate from #BuildStages where OrderDate is not null;

    -- recompute every courier of the affected days from gold.DeliveryStages
    -- averages in decimal: avg of integers would cut 9.5 down to 9
    select
        S.OrderDate,
        S.CourierID,
        C.FullName as CourierName,
        CI.Name as City,
        count(*) as Orders,
        count(case when S.Status = N'Delivered' then 1 end) as Delivered,
        count(case when S.Status = N'Cancelled' then 1 end) as Cancelled,
        count(case when S.Status = N'InProgress' then 1 end) as InProgress,
        cast(avg(case when S.Status = N'Delivered'
                      then cast(S.MinWaiting as decimal(9,2)) end) as decimal(5,1)) as AvgWaitingMin,
        cast(avg(case when S.Status = N'Delivered'
                      then cast(S.MinTotal as decimal(9,2)) end) as decimal(5,1)) as AvgTotalMin
    into #BuildDaily
    from gold.DeliveryStages as S
    left join GemoGoDB.dbo.Couriers as C
        on C.CourierID = S.CourierID
    left join GemoGoDB.dbo.Cities as CI
        on CI.CityID = C.CityID
    where S.OrderDate in (select D.OrderDate from @Days as D)
      and S.CourierID is not null
    group by S.OrderDate, S.CourierID, C.FullName, CI.Name;

    -- one merge, restricted to the affected days; a row is updated only when
    -- a value really changed, so a second run writes no history row
    merge gold.CourierDaily with (holdlock) as T
    using #BuildDaily as S
        on T.OrderDate = S.OrderDate
       and T.CourierID = S.CourierID
    when matched
        and exists (
            select S.CourierName, S.City, S.Orders, S.Delivered, S.Cancelled,
                   S.InProgress, S.AvgWaitingMin, S.AvgTotalMin
            except
            select T.CourierName, T.City, T.Orders, T.Delivered, T.Cancelled,
                   T.InProgress, T.AvgWaitingMin, T.AvgTotalMin
        )
        then update set
            CourierName = S.CourierName,
            City = S.City,
            Orders = S.Orders,
            Delivered = S.Delivered,
            Cancelled = S.Cancelled,
            InProgress = S.InProgress,
            AvgWaitingMin = S.AvgWaitingMin,
            AvgTotalMin = S.AvgTotalMin
    when not matched by target
        then insert (OrderDate, CourierID, CourierName, City, Orders,
                     Delivered, Cancelled, InProgress, AvgWaitingMin, AvgTotalMin)
        values (S.OrderDate, S.CourierID, S.CourierName, S.City, S.Orders,
                S.Delivered, S.Cancelled, S.InProgress, S.AvgWaitingMin, S.AvgTotalMin)
    -- rows of other days are never touched
    when not matched by source
        and T.OrderDate in (select D.OrderDate from @Days as D)
        then delete
    output $action into @Changes (MergeAction);

    select
        @DailyInserted = count(case when MergeAction = N'INSERT' then 1 end),
        @DailyUpdated = count(case when MergeAction = N'UPDATE' then 1 end),
        @DailyDeleted = count(case when MergeAction = N'DELETE' then 1 end)
    from @Changes;

    commit transaction;
end;
go

-- step 3c: lake vs app, one row for each order and column that differ
-- the lake times are in Tbilisi time, like the times in GemoGoDB
select
    S.OrderID,
    X.ColumnName,
    X.GemoGoDBValue,
    X.LakeValue
from gold.DeliveryStages as S
left join GemoGoDB.dbo.Orders as O
    on O.OrderID = S.OrderID
cross apply (values
    (N'AssignedAt / AcceptedAt', O.AcceptedAt, S.AssignedAt),
    (N'PickedUpAt', O.PickedUpAt, S.PickedUpAt),
    (N'DeliveredAt', O.DeliveredAt, S.DeliveredAt),
    (N'CancelledAt', O.CancelledAt, S.CancelledAt)
) as X (ColumnName, GemoGoDBValue, LakeValue)
-- null-safe test: a value against a null is a difference too
where not exists (select X.GemoGoDBValue intersect select X.LakeValue)
order by S.OrderID, X.ColumnName;
go
use GemoGoLake;
go

-- STEP 4
-- step 4c: erase the location history of one courier from every layer.
-- the delivery times belong to the orders and are kept; only the coordinates go.
--
-- the places that store a location, all of them found with the column list at
-- the end of the -- STEP 4 RUN section:
--   bronze.CourierEvents.RawJson   the location key of the raw line
--   silver.CourierEvents.Lat, Lon  the parsed coordinates
--   silver.Quarantine.RawJson      the raw line of a quarantined event
-- gold keeps no coordinates at all, and silver.vw_CourierEventsParsed is a view,
-- so it is clean as soon as bronze is.
create or alter procedure ops.usp_EraseCourierLocation
    @CourierID int,
    @BronzeErased int = null output,
    @SilverErased int = null output,
    @QuarantineErased int = null output
as
begin
    set nocount on;
    set xact_abort on;

    if @CourierID is null
        throw 50003, 'ops.usp_EraseCourierLocation needs a courier.', 1;

    set @BronzeErased = 0;
    set @SilverErased = 0;
    set @QuarantineErased = 0;

    begin try
        begin transaction;

        -- the only exception to "bronze is never changed": the trigger is turned
        -- off for this one statement and turned on again straight away
        alter table bronze.CourierEvents
            disable trigger trg_CourierEvents_AppendOnly;

        -- json_modify with null removes the key, for the object of app 4.x
        -- and for the text of app 3.x alike
        update bronze.CourierEvents
        set RawJson = json_modify(RawJson, '$.location', null)
        where try_convert(int, json_value(RawJson, '$.courier_id')) = @CourierID
          and (json_value(RawJson, '$.location') is not null       -- app 3.x text
            or json_query(RawJson, '$.location') is not null);     -- app 4.x object

        set @BronzeErased = @@rowcount;

        alter table bronze.CourierEvents
            enable trigger trg_CourierEvents_AppendOnly;

        update silver.CourierEvents
        set Lat = null,
            Lon = null
        where CourierID = @CourierID
          and (Lat is not null or Lon is not null);

        set @SilverErased = @@rowcount;

        -- a quarantined line keeps its raw json, so it keeps a location too
        update silver.Quarantine
        set RawJson = json_modify(RawJson, '$.location', null)
        where try_convert(int, json_value(RawJson, '$.courier_id')) = @CourierID
          and (json_value(RawJson, '$.location') is not null
            or json_query(RawJson, '$.location') is not null);

        set @QuarantineErased = @@rowcount;

        commit transaction;
    end try
    begin catch
        if xact_state() <> 0
            rollback transaction;

        -- the rollback undoes the disable as well; this only makes sure
        if exists (
            select 1
            from sys.triggers
            where object_id = object_id(N'bronze.trg_CourierEvents_AppendOnly')
              and is_disabled = 1
        )
            alter table bronze.CourierEvents
                enable trigger trg_CourierEvents_AppendOnly;

        ;throw;
    end catch;
end;
go

-- STEP 4 RUN
-- these queries are run by hand after Night 2 of the test of step 5, in this
-- order. they are commented out so that the script itself changes nothing.
/*
use GemoGoLake;
go

-- 4a. the report of 10 October as it is now
select OrderDate, CourierID, CourierName, City, Orders, Delivered, Cancelled,
       InProgress, AvgWaitingMin, AvgTotalMin
from   gold.CourierDaily
where  OrderDate = '2026-10-10'
order  by CourierID;

-- 4a. the same report as it was at the checkpoint after_night1
declare @AfterNight1 datetime2 =
    (select TakenAtUtc from ops.Checkpoints where Name = N'after_night1');

select OrderDate, CourierID, CourierName, City, Orders, Delivered, Cancelled,
       InProgress, AvgWaitingMin, AvgTotalMin
from   gold.CourierDaily for system_time as of @AfterNight1
where  OrderDate = '2026-10-10'
order  by CourierID;

-- 4a. every version of that row, current and historical
select ValidFrom, ValidTo, OrderDate, CourierID, Orders, Delivered, Cancelled,
       InProgress, AvgWaitingMin, AvgTotalMin
from   gold.CourierDaily for system_time all
where  OrderDate = '2026-10-10'
order  by CourierID, ValidFrom;
go

-- 4b. the checkpoint before the accident
insert ops.Checkpoints (Name) values (N'before_accident');
go

-- AS OF @T returns the version whose period contains @T, and the period is
-- half open: ValidFrom <= @T < ValidTo. A row that the delete closes at exactly
-- @T is therefore already gone at @T. The checkpoint and the transaction of the
-- delete are stamped from the same clock, whose tick is about a millisecond, so
-- two statements that follow each other can land on the same tick: we wait
-- until the clock has moved past the checkpoint before the delete runs.
declare @Taken datetime2 =
    (select TakenAtUtc from ops.Checkpoints where Name = N'before_accident');

while sysutcdatetime() <= @Taken
    waitfor delay '00:00:00.010';
go

-- 4b. the "cleanup" that someone wrote by mistake
delete from gold.CourierDaily where City = N'Batumi';
select @@rowcount as RowsDeleted;
go

-- 4b. the restore: the rows of Batumi, exactly as they were before the accident
declare @BeforeAccident datetime2 =
    (select TakenAtUtc from ops.Checkpoints where Name = N'before_accident');

insert gold.CourierDaily
    (OrderDate, CourierID, CourierName, City, Orders, Delivered, Cancelled,
     InProgress, AvgWaitingMin, AvgTotalMin)
select OrderDate, CourierID, CourierName, City, Orders, Delivered, Cancelled,
       InProgress, AvgWaitingMin, AvgTotalMin
from   gold.CourierDaily for system_time as of @BeforeAccident
where  City = N'Batumi';

select @@rowcount as RowsRestored;
go

-- 4b. C3 again: it has to be the same report as before the accident
select OrderDate, CourierID, CourierName, City, Orders, Delivered,
       Cancelled, InProgress, AvgWaitingMin, AvgTotalMin
from   gold.CourierDaily
order  by OrderDate, CourierID;
go

-- 4c. what there is to erase for courier 5, before the erasure
select N'bronze lines with a location' as What, count(*) as N
from   bronze.CourierEvents
where  try_convert(int, json_value(RawJson, '$.courier_id')) = 5
  and  (json_value(RawJson, '$.location') is not null
     or json_query(RawJson, '$.location') is not null)
union all
select N'silver events with a location', count(*)
from   silver.CourierEvents
where  CourierID = 5 and (Lat is not null or Lon is not null)
union all
select N'quarantine lines with a location', count(*)
from   silver.Quarantine
where  try_convert(int, json_value(RawJson, '$.courier_id')) = 5
  and  (json_value(RawJson, '$.location') is not null
     or json_query(RawJson, '$.location') is not null);

-- 4c. the delivery times of courier 5 before the erasure, to compare afterwards
select OrderID, CourierID, OrderDate, Status, AssignedAt, ArrivedRestaurantAt,
       PickedUpAt, ArrivedCustomerAt, DeliveredAt,
       MinToRestaurant, MinWaiting, MinToCustomer, MinHandover, MinTotal
from   gold.DeliveryStages
where  CourierID = 5;
go

-- 4c. the erasure itself
declare @B int, @S int, @Q int;

exec ops.usp_EraseCourierLocation
    @CourierID        = 5,
    @BronzeErased     = @B output,
    @SilverErased     = @S output,
    @QuarantineErased = @Q output;

select @B as BronzeErased, @S as SilverErased, @Q as QuarantineErased;
go

-- 4c. the proof: not one coordinate of courier 5 is left anywhere
select N'bronze' as Layer, count(*) as LocationsLeft
from   bronze.CourierEvents
where  try_convert(int, json_value(RawJson, '$.courier_id')) = 5
  and  (json_value(RawJson, '$.location') is not null
     or json_query(RawJson, '$.location') is not null)
union all
select N'silver', count(*)
from   silver.CourierEvents
where  CourierID = 5 and (Lat is not null or Lon is not null)
union all
select N'quarantine', count(*)
from   silver.Quarantine
where  try_convert(int, json_value(RawJson, '$.courier_id')) = 5
  and  (json_value(RawJson, '$.location') is not null
     or json_query(RawJson, '$.location') is not null)
union all
select N'parsing view', count(*)
from   silver.vw_CourierEventsParsed
where  CourierID = 5 and (Lat is not null or Lon is not null);

-- 4c. the raw lines of courier 5 after the erasure: everything else is still there
select LoadID, SourceFile, RawJson
from   bronze.CourierEvents
where  try_convert(int, json_value(RawJson, '$.courier_id')) = 5
order  by LoadID;

-- 4c. the delivery times did not change
select OrderID, CourierID, OrderDate, Status, AssignedAt, ArrivedRestaurantAt,
       PickedUpAt, ArrivedCustomerAt, DeliveredAt,
       MinToRestaurant, MinWaiting, MinToCustomer, MinHandover, MinTotal
from   gold.DeliveryStages
where  CourierID = 5;

-- 4c. how the three places were found: every column of the lake that could
-- hold a coordinate or a raw line
select  s.name as SchemaName, t.name as TableName, c.name as ColumnName,
        ty.name as DataType
from    sys.columns  as c
join    sys.tables   as t  on t.object_id = c.object_id
join    sys.schemas  as s  on s.schema_id = t.schema_id
join    sys.types    as ty on ty.user_type_id = c.user_type_id
where   s.name in (N'bronze', N'silver', N'gold', N'ref', N'ops')
  and  (c.name like N'%Lat%' or c.name like N'%Lon%'
     or c.name like N'%Location%' or c.name like N'%Json%')
order   by s.name, t.name, c.name;
go
*/

-- STEP 5
-- step 5a: one procedure per night. it writes a Running row, loads silver and
-- builds gold in one transaction, and finishes the row with Succeeded and the
-- counts, or with Failed and the error.
create or alter procedure ops.usp_RunNight
    @File nvarchar(100)
as
begin
    set nocount on;
    set xact_abort on;

    declare @RunID int,
            @LinesRead int, @Inserted int, @Updated int, @Deleted int,
            @DuplicatesIgnored int, @Quarantined int,
            @GoldOrders int, @DailyInserted int, @DailyUpdated int,
            @DailyDeleted int,
            @Message nvarchar(2000);

    -- a night that has nothing in bronze never started, so it gets no log row
    if not exists (
        select 1 from bronze.CourierEvents where SourceFile = @File
    )
    begin
        set @Message = N'No bronze line has SourceFile '
            + isnull(@File, N'(null)')
            + N'. Load the file into bronze.CourierEvents first.';
        ;throw 50002, @Message, 1;
    end;

    -- outside the transaction on purpose: a rollback must not take the log away
    insert ops.RunLog (SourceFile, Status)
    values (@File, N'Running');

    set @RunID = scope_identity();

    begin try
        begin transaction;

        exec silver.usp_LoadFile
            @File              = @File,
            @LinesRead         = @LinesRead output,
            @Inserted          = @Inserted output,
            @Updated           = @Updated output,
            @Deleted           = @Deleted output,
            @DuplicatesIgnored = @DuplicatesIgnored output,
            @Quarantined       = @Quarantined output;

        exec gold.usp_Build
            @File          = @File,
            @GoldOrders    = @GoldOrders output,
            @DailyInserted = @DailyInserted output,
            @DailyUpdated  = @DailyUpdated output,
            @DailyDeleted  = @DailyDeleted output;

        commit transaction;

        update ops.RunLog
        set FinishedAt        = sysdatetime(),
            Status            = N'Succeeded',
            LinesRead         = @LinesRead,
            SilverInserted    = @Inserted,
            SilverUpdated     = @Updated,
            SilverDeleted     = @Deleted,
            DuplicatesIgnored = @DuplicatesIgnored,
            Quarantined       = @Quarantined,
            GoldOrders        = @GoldOrders,
            DailyInserted     = @DailyInserted,
            DailyUpdated      = @DailyUpdated,
            DailyDeleted      = @DailyDeleted
        where RunID = @RunID;
    end try
    begin catch
        -- nothing of this night stays in silver or gold
        if xact_state() <> 0
            rollback transaction;

        update ops.RunLog
        set FinishedAt   = sysdatetime(),
            Status       = N'Failed',
            ErrorMessage = error_message()
        where RunID = @RunID;

        ;throw;
    end catch;
end;
go

-- STEP 5 TEST
-- the test of step 5b, in the order it has to be run. the graders run it
-- themselves, so it is commented out here.
/*
-- 0. GemoGoDB in its final state: Project 3, Appendix A, then GemoGoDB_Night2.sql
-- 1. run this script (GemoGoLake, empty bronze)

-- 2. Night 1: run the File 1 script of Appendix A, then twice:
exec GemoGoLake.ops.usp_RunNight
     @File = N'courier_events_2026-10-01_to_10.json';
exec GemoGoLake.ops.usp_RunNight
     @File = N'courier_events_2026-10-01_to_10.json';
insert GemoGoLake.ops.Checkpoints (Name) values (N'after_night1');
--    run C1-C4, save the results

-- 3. Night 2: run the File 2 script of Appendix A, then twice:
exec GemoGoLake.ops.usp_RunNight @File = N'courier_events_2026-10-11.json';
exec GemoGoLake.ops.usp_RunNight @File = N'courier_events_2026-10-11.json';
--    run C1-C5, save the results

-- 4. step 4: time travel, the accident and the restore, the erasure
--    (the -- STEP 4 RUN section above)

-- 5. rebuild from bronze: empty silver and gold (delete, not drop),
--    run Night 1 and Night 2 again (once each), run C1-C3 again
*/

-- the checks C1-C4 of step 5b. C5 is the reconciliation query of step 3c.
/*
use GemoGoLake;
go

-- C1. how many rows in each layer
select N'bronze lines' as What, count(*) as N from bronze.CourierEvents
union all select N'silver events',   count(*) from silver.CourierEvents
union all select N'quarantine',      count(*) from silver.Quarantine
union all select N'gold orders',     count(*) from gold.DeliveryStages
union all select N'gold daily rows', count(*) from gold.CourierDaily;

select Reason, count(*) as N from silver.Quarantine group by Reason;

-- C2. one row per order
select OrderID, CourierID, OrderDate, Status,
       MinToRestaurant, MinWaiting, MinToCustomer, MinHandover, MinTotal
from   gold.DeliveryStages
order  by OrderID;

-- C3. the daily courier report
select OrderDate, CourierID, CourierName, City, Orders, Delivered,
       Cancelled, InProgress, AvgWaitingMin, AvgTotalMin
from   gold.CourierDaily
order  by OrderDate, CourierID;

-- C4. what each run did
select RunID, SourceFile, Status, LinesRead, SilverInserted,
       SilverUpdated, SilverDeleted, DuplicatesIgnored, Quarantined,
       GoldOrders, DailyInserted, DailyUpdated, DailyDeleted
from   ops.RunLog
order  by RunID;
go
*/

-- the rebuild from bronze of test step 5: silver and gold are emptied with
-- delete, bronze is never touched, and both nights are run again
/*
use GemoGoLake;
go

delete from gold.CourierDaily;
delete from gold.DeliveryStages;
delete from silver.CourierEvents;
delete from silver.Quarantine;
go

exec ops.usp_RunNight @File = N'courier_events_2026-10-01_to_10.json';
exec ops.usp_RunNight @File = N'courier_events_2026-10-11.json';
go
*/
