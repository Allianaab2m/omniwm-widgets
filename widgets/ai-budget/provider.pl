#!/usr/bin/perl
# ai-budget ウィジェットの provider。OmniWM とは stdin / stdout の JSON Lines でやりとりする
# （https://omniwm.app/omnishell/reference/providers/）。
# refreshMinutes ごと，または "refresh" アクションを受けたときに claude -p "/usage" で使用率を取り，
#   ["event", "usage", {"limits": [{"label": "Session", "percent": 4, "resets": "Dec 21 at 3:50am"}, ...],
#                       "activity": [{"label": "Last 24h", "text": "391 requests · 4 sessions"}, ...],
#                       "updated": "14:05"}]
#   ["state", "error", null]
# を送る。stdin が閉じたら（OmniWM がウィジェットを止めたら）終わる。
# 追加のモジュールを入れなくて済むよう，macOS 標準の perl と JSON::PP だけで書いている。
use strict;
use warnings;
use JSON::PP;
use IO::Select;
use POSIX qw(strftime);

$| = 1;
my $json = JSON::PP->new->utf8->canonical->allow_nonref;

my $options = eval { decode_json($ENV{OMNIWM_PROVIDER_OPTIONS} // '{}') } || {};
my $interval = 60 * (($options->{refreshMinutes} // 5) || 5);

# OmniWM から起動されると PATH に Nix のプロファイルが入っていないので，置き場所を直接探す
my $user = getpwuid($<);
# USER が無いと claude がログイン情報を見つけられず，/usage に使用率が出ない
$ENV{USER} = $user;
# （~/.local/bin の claude は古いことがあるので PATH より Nix を優先する）
my ($claude) = grep { -x $_ } (
    "/etc/profiles/per-user/$user/bin/claude",
    "$ENV{HOME}/.nix-profile/bin/claude",
    map { "$_/claude" } split(/:/, $ENV{PATH} // ''),
);

sub send_frame {
    print $json->encode([@_]), "\n";
}

# 使用率と利用状況を返す。limits の先頭は必ず 5 時間セッション。失敗したら undef とエラー文を返す。
# /usage は Claude Code の中で処理されるコマンドなので，モデルは呼ばれず使用量も増えない
sub usage {
    return (undef, 'claude not found') unless $claude;
    my $pid = open(my $fh, '-|') // return (undef, "cannot fork: $!");
    if (!$pid) {
        # stdin は OmniWM との通信路なので，claude に読ませない
        open(STDIN, '<', '/dev/null');
        chdir '/';
        # フックやプラグインを動かさず，セッションの記録も残さない
        exec($claude, '-p', '/usage', '--output-format', 'json', '--safe-mode', '--no-session-persistence')
            or POSIX::_exit(127);
    }
    my $output = do { local $/; <$fh> };
    close($fh);
    return (undef, "claude exited with status " . ($? >> 8)) if $?;
    my $report = eval { decode_json($output) };
    return (undef, 'claude output is not JSON') unless ref $report eq 'HASH';
    my (@limits, @activity);
    for my $line (split /\n/, $report->{result} // '') {
        # 例: "Current session: 3% used · 5m of 5h · resets Dec 21 at 3:50am (Asia/Tokyo)"
        #     "Current week (Fable): 0% used · resets Dec 27 at 6pm (Asia/Tokyo)"
        if ($line =~ /^Current (session|week)(?: \((.+?)\))?:\s*(\d+(?:\.\d+)?)% used/) {
            my ($label, $model, $percent) = (ucfirst $1, $2, $3);
            $label .= " ($model)" if defined $model;
            my ($resets) = $line =~ /\bresets (.+?)(?: \([^)]*\))?\s*$/;
            push @limits, { label => $label, percent => $percent + 0, resets => $resets };
        }
        # 例: "Last 24h · 391 requests · 4 sessions"
        elsif ($line =~ /^(Last \S+) \x{b7} (.+)/) {
            push @activity, { label => $1, text => $2 };
        }
    }
    return (undef, 'no session usage in /usage output') unless @limits && $limits[0]{label} eq 'Session';
    return ({ limits => \@limits, activity => \@activity, updated => strftime('%H:%M', localtime) }, undef);
}

sub refresh {
    my ($usage, $error) = usage();
    send_frame('event', 'usage', $usage) if $usage;
    # 失敗しても前回の値は残し，エラーだけ知らせる
    send_frame('state', 'error', $error);
    return $error;
}

sub handle {
    my ($line) = @_;
    my $frame = eval { decode_json($line) };
    return unless ref $frame eq 'ARRAY' && ($frame->[0] // '') eq 'action';
    my (undef, $id, $name) = @$frame;
    if ($name eq 'refresh') {
        my $error = refresh();
        send_frame('result', $id, defined $error ? JSON::PP::false : JSON::PP::true, $error);
    } else {
        send_frame('result', $id, JSON::PP::false, "unknown action: $name");
    }
}

my $stdin = IO::Select->new(\*STDIN);
my $buffer = '';
my $next = 0;
while (1) {
    my $wait = $next - time;
    if ($wait <= 0) {
        refresh();
        $next = time + $interval;
        next;
    }
    next unless $stdin->can_read($wait);
    my $read = sysread(STDIN, my $chunk, 65536);
    last unless $read;
    $buffer .= $chunk;
    while ($buffer =~ s/\A([^\n]*)\n//) {
        handle($1);
    }
}
