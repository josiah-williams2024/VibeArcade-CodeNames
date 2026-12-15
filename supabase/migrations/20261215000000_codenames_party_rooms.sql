begin;

alter table codenames_private.rooms
    add column round integer not null default 0,
    add column playing boolean not null default false;

alter table codenames_private.members drop constraint members_seat_check;
alter table codenames_private.members add constraint members_seat_check
    check (seat in ('red-spymaster', 'red-operative', 'blue-spymaster', 'blue-operative', 'spectator'));

create function codenames_private.assign_guest_seat(target_room uuid, requested_seat text)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    player uuid := auth.uid();
begin
    if player is null or requested_seat is null or requested_seat not in
        ('red-operative', 'blue-spymaster', 'blue-operative', 'spectator') then
        raise exception 'Choose a valid guest seat';
    end if;

    if requested_seat <> 'spectator' and (
        select count(*) from codenames_private.members m
        where m.room_id = target_room and m.user_id <> player and m.seat <> 'spectator'
    ) + 1 + (
        select count(*)
        from (values ('red-operative'), ('blue-spymaster'), ('blue-operative')) required(role)
        where required.role <> requested_seat and not exists (
            select 1 from codenames_private.members m
            where m.room_id = target_room and m.user_id <> player and m.seat = required.role
        )
    ) > 8 then
        raise exception 'Remaining seats are reserved for vacant roles';
    end if;

    insert into codenames_private.members (room_id, user_id, seat)
    values (target_room, player, requested_seat)
    on conflict (room_id, user_id) do update set seat = excluded.seat;
end;
$$;

create or replace function public.join_codenames_room(invite_token uuid, requested_seat text)
returns table (room_id uuid, seat text)
language plpgsql security definer set search_path = ''
as $$
declare
    match_playing boolean;
begin
    select r.id, r.playing into room_id, match_playing
    from codenames_private.rooms r where r.invite = invite_token for update;
    if room_id is null then raise exception 'Invalid room invite'; end if;

    select m.seat into seat from codenames_private.members m
    where m.room_id = join_codenames_room.room_id and m.user_id = auth.uid();
    if seat is null then
        if match_playing and requested_seat <> 'spectator' then
            raise exception 'Match in progress. Join as a spectator.';
        end if;
        perform codenames_private.assign_guest_seat(room_id, requested_seat);
        seat := requested_seat;
    end if;
    return next;
end;
$$;

create function public.switch_codenames_seat(target_room uuid, requested_seat text)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    room codenames_private.rooms%rowtype;
begin
    select * into room from codenames_private.rooms where id = target_room for update;
    if room.id is null or room.playing or room.host_id = auth.uid() or not exists (
        select 1 from codenames_private.members
        where room_id = target_room and user_id = auth.uid()
    ) then
        raise exception 'Guest roles can only change in the lobby';
    end if;
    perform codenames_private.assign_guest_seat(target_room, requested_seat);
end;
$$;

create function public.set_codenames_round(target_room uuid, playing boolean)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
    room codenames_private.rooms%rowtype;
    roster jsonb;
begin
    select * into room from codenames_private.rooms where id = target_room for update;
    if room.id is null or room.host_id is distinct from auth.uid() then
        raise exception 'Only the host can change the round';
    end if;

    if playing and (
        select count(distinct seat) from codenames_private.members
        where room_id = target_room and seat <> 'spectator'
    ) <> 4 then
        raise exception 'Fill all four player roles';
    end if;

    update codenames_private.rooms r set
        playing = set_codenames_round.playing,
        round = r.round + case when set_codenames_round.playing and not r.playing then 1 else 0 end
    where r.id = target_room returning r.* into room;

    select jsonb_agg(jsonb_build_object('user_id', m.user_id, 'seat', m.seat))
    into roster from codenames_private.members m where m.room_id = target_room;
    return jsonb_build_object('round', room.round, 'members', roster);
end;
$$;

create or replace function codenames_private.can_broadcast_on(topic text, sending boolean)
returns boolean language sql stable security definer set search_path = ''
as $$
    select exists (
        select 1 from codenames_private.members m
        join codenames_private.rooms r on r.id = m.room_id
        where m.user_id = auth.uid()
          and (
              (topic = 'codenames:' || r.id || ':board'
                  and (not sending or r.host_id = m.user_id))
              or (r.playing and topic = 'codenames:' || r.id || ':key:' || r.round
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

revoke execute on function codenames_private.assign_guest_seat(uuid, text) from public, anon, authenticated;
revoke execute on function public.switch_codenames_seat(uuid, text) from public, anon;
revoke execute on function public.set_codenames_round(uuid, boolean) from public, anon;
grant execute on function public.switch_codenames_seat(uuid, text) to authenticated;
grant execute on function public.set_codenames_round(uuid, boolean) to authenticated;

commit;
