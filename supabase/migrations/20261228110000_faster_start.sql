-- Only one sandbox at a time can refresh the statistics, so visitors who start
-- together wait for each other. A smaller sample plans just as well and takes a
-- fraction of the time.
alter function core.refresh_statistics() set default_statistics_target = 30;
