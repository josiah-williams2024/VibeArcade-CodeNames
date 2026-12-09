begin;

alter table codenames_private.members drop constraint members_room_id_seat_key;

create unique index codenames_one_spymaster_per_team
on codenames_private.members (room_id, seat)
where seat in ('red-spymaster', 'blue-spymaster');

create or replace function public.join_codenames_room(invite_token uuid, requested_seat text)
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

commit;
