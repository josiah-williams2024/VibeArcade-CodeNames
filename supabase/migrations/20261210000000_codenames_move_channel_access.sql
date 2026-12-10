begin;

-- Let a member join and send on their own move channel.
-- The host can still read all move channels in the room.
create or replace function codenames_private.can_broadcast_on(topic text, sending boolean)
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

commit;
