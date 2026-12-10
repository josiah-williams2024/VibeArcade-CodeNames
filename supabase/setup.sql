-- Fresh Supabase project only. See the README for dashboard setup.
begin;

create schema if not exists codenames_private;

create table codenames_private.rooms (
    id uuid primary key default gen_random_uuid(),
    invite uuid not null unique default gen_random_uuid(),
    host_id uuid not null references auth.users(id),
    created_at timestamptz not null default now()
);

create table codenames_private.members (
    room_id uuid not null references codenames_private.rooms(id) on delete cascade,
    user_id uuid not null references auth.users(id),
    seat text not null check (seat in (
        'red-spymaster', 'red-operative', 'blue-spymaster', 'blue-operative'
    )),
    primary key (room_id, user_id)
);

create unique index codenames_one_spymaster_per_team
on codenames_private.members (room_id, seat)
where seat in ('red-spymaster', 'blue-spymaster');

alter table codenames_private.rooms enable row level security;
alter table codenames_private.members enable row level security;

create function public.create_codenames_room()
returns table (room_id uuid, invite_token uuid)
language plpgsql security definer set search_path = ''
as $$
declare
    player uuid := auth.uid();
begin
    if player is null then
        raise exception 'Sign in before creating a room';
    end if;

    insert into codenames_private.rooms (host_id) values (player)
    returning id, invite into room_id, invite_token;

    insert into codenames_private.members (room_id, user_id, seat)
    values (room_id, player, 'red-spymaster');
    return next;
end;
$$;

create function public.join_codenames_room(invite_token uuid, requested_seat text)
returns table (room_id uuid, seat text)
language plpgsql security definer set search_path = ''
as $$
declare
    player uuid := auth.uid();
begin
    if player is null then
        raise exception 'Sign in before joining a room';
    end if;

    select r.id into room_id from codenames_private.rooms r
    where r.invite = invite_token for update;

    if room_id is null then
        raise exception 'Invalid room invite';
    end if;

    select m.seat into seat from codenames_private.members m
    where m.room_id = join_codenames_room.room_id and m.user_id = player;

    if seat is null then
        if requested_seat is null or requested_seat not in (
            'red-operative', 'blue-spymaster', 'blue-operative'
        ) then
            raise exception 'Choose a valid guest seat';
        end if;

        if (select count(*) from codenames_private.members m
            where m.room_id = join_codenames_room.room_id) >= 8 then
            raise exception 'Codenames room is full';
        end if;

        -- Keep a place open for each required role that is still vacant.
        if (select count(*) from codenames_private.members m
            where m.room_id = join_codenames_room.room_id) + 1 + (
                select count(*)
                from (values ('red-operative'), ('blue-spymaster'), ('blue-operative')) required(role)
                where required.role <> requested_seat and not exists (
                    select 1 from codenames_private.members m
                    where m.room_id = join_codenames_room.room_id and m.seat = required.role
                )
            ) > 8 then
            raise exception 'Remaining seats are reserved for vacant roles';
        end if;

        insert into codenames_private.members (room_id, user_id, seat)
        values (room_id, player, requested_seat);
        seat := requested_seat;
    end if;
    return next;
end;
$$;

create function public.codenames_room_roster(target_room uuid)
returns table (user_id uuid, seat text)
language sql stable security definer set search_path = ''
as $$
    select m.user_id, m.seat from codenames_private.members m
    where m.room_id = target_room
      and exists (
          select 1 from codenames_private.members caller
          where caller.room_id = target_room and caller.user_id = auth.uid()
      );
$$;

revoke execute on function public.create_codenames_room() from public, anon;
revoke execute on function public.join_codenames_room(uuid, text) from public, anon;
revoke execute on function public.codenames_room_roster(uuid) from public, anon;
grant execute on function public.create_codenames_room() to authenticated;
grant execute on function public.join_codenames_room(uuid, text) to authenticated;
grant execute on function public.codenames_room_roster(uuid) to authenticated;

-- Shared board and key topics accept updates only from the host. Each player
-- reads and sends on their own move topic. The host reads every move topic.
create function codenames_private.can_broadcast_on(topic text, sending boolean)
returns boolean
language sql stable security definer set search_path = ''
as $$
    select exists (
        select 1 from codenames_private.members m
        join codenames_private.rooms r on r.id = m.room_id
        where m.user_id = auth.uid()
          and (
              (topic = 'codenames:' || r.id || ':board'
                  and (not sending or r.host_id = m.user_id))
              or (topic = 'codenames:' || r.id || ':key'
                  and case when sending then r.host_id = m.user_id
                      else m.seat in ('red-spymaster', 'blue-spymaster') end)
              or (topic = 'codenames:' || r.id || ':action:' || m.user_id)
              or (not sending and r.host_id = m.user_id and exists (
                  select 1 from codenames_private.members sender
                  where sender.room_id = r.id
                    and topic = 'codenames:' || r.id || ':action:' || sender.user_id
              ))
          )
    );
$$;

revoke execute on function codenames_private.can_broadcast_on(text, boolean)
    from public, anon;
grant execute on function codenames_private.can_broadcast_on(text, boolean)
    to authenticated;

create policy "Codenames players receive permitted broadcasts"
on realtime.messages for select to authenticated
using (extension = 'broadcast'
    and codenames_private.can_broadcast_on(realtime.topic(), false));

create policy "Codenames players send permitted broadcasts"
on realtime.messages for insert to authenticated
with check (extension = 'broadcast'
    and codenames_private.can_broadcast_on(realtime.topic(), true));

commit;
