begin;

create or replace function public.set_codenames_round(target_room uuid, playing boolean)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
    room codenames_private.rooms%rowtype;
    roster jsonb;
    cooperative boolean;
begin
    select * into room from codenames_private.rooms where id = target_room for update;
    if room.id is null or room.host_id is distinct from auth.uid() then
        raise exception 'Only the host can change the round';
    end if;

    select count(*) = 2 and count(*) filter (where seat in ('red-operative', 'blue-operative')) = 1
    into cooperative from codenames_private.members
    where room_id = target_room and seat <> 'spectator';

    if playing and not cooperative and (
        select count(distinct seat) from codenames_private.members
        where room_id = target_room and seat <> 'spectator'
    ) <> 4 then
        raise exception 'Seat one operative for co-op or fill all four team roles';
    end if;

    update codenames_private.rooms r set
        playing = set_codenames_round.playing,
        round = r.round + case when set_codenames_round.playing and not r.playing then 1 else 0 end
    where r.id = target_room returning r.* into room;

    select jsonb_agg(jsonb_build_object('user_id', m.user_id, 'seat', m.seat))
    into roster from codenames_private.members m where m.room_id = target_room;
    return jsonb_build_object('round', room.round, 'members', roster, 'cooperative', cooperative);
end;
$$;

commit;
