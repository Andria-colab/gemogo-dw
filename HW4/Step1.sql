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
