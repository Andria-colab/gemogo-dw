-- group members: Lizi Makharadze, Ana Maisuradze, Andria Beridze, Luka Akirtava
-- GemoGo Project 4 

-- Step 1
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

-- step 1b:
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
