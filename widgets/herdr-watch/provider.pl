#!/usr/bin/perl
# herdr-watch の provider。OmniWM とは stdin / stdout の JSON Lines でやりとりする
# （https://omniwm.app/omnishell/reference/providers/）。
# herdr のソケット（~/.config/herdr/herdr.sock，1 行 1 JSON）につなぎ，変化を購読して，変わったときだけ
#   ["event", "agents", {"agents": [{"pane": "wDH:pA", "status": "working", "title": "...", "workspace": "dotfiles",
#                                    "focused": true}, ...],
#                        "port": 50123, "token": "..."}]
#   ["state", "error", null]
# を送る。herdr が動いていなければ "agents": null を送り，数秒おきにつなぎ直す。
# HTTP で POST /focus（本文は pane の ID）を受けると，herdr をその agent に切り替え，herdr を表示している
# Ghostty のウィンドウにフォーカスを移す。stdin が閉じたら終わる。
use strict;
use warnings;
use JSON::PP;
use IO::Select;
use IO::Socket::INET;
use IO::Socket::UNIX;
use POSIX ();
use Time::HiRes qw(time);

$| = 1;
$SIG{PIPE} = 'IGNORE';
my $json = JSON::PP->new->utf8->canonical->allow_nonref;
my $socketPath = $ENV{HERDR_SOCKET_PATH} || "$ENV{HOME}/.config/herdr/herdr.sock";
my ($omniwmctl) = grep { -x $_ } ('/run/current-system/sw/bin/omniwmctl', '/opt/homebrew/bin/omniwmctl');
my $host = (split /\./, (POSIX::uname())[1])[0];

my $RETRY = 5;        # herdr につながらないときの間隔（秒）
my $POLL = 30;        # イベントに出ない変化（タイトルなど）を拾う間隔（秒）
my $DEBOUNCE = 0.15;  # 続けて来たイベントをまとめる時間（秒）

sub send_frame { print $json->encode([@_]), "\n" }

sub connect_herdr {
    return IO::Socket::UNIX->new(Type => SOCK_STREAM, Peer => $socketPath);
}

# 1 リクエスト 1 接続。result を返す。失敗したら undef とエラー文
sub request {
    my ($method, $params) = @_;
    my $socket = connect_herdr() or return (undef, 'herdr is not running');
    syswrite($socket, $json->encode({ id => 'omniwm', method => $method, params => $params || {} }) . "\n");
    my $select = IO::Select->new($socket);
    my $buffer = '';
    my $deadline = time + 3;
    while ($buffer !~ /\n/) {
        my $left = $deadline - time;
        return (undef, "herdr did not answer $method") if $left <= 0 || !$select->can_read($left);
        sysread($socket, $buffer, 65536, length $buffer) or last;
    }
    my $reply = eval { decode_json($buffer) };
    return (undef, "herdr sent an unreadable answer to $method") unless ref $reply eq 'HASH';
    return (undef, $reply->{error}{message} // 'herdr returned an error') if $reply->{error};
    return ($reply->{result}, undef);
}

my ($events, $eventBuffer, $subscribed) = (undef, '', '');

sub unsubscribe {
    close($events) if $events;
    ($events, $eventBuffer, $subscribed) = (undef, '', '');
}

# agent の状態の変化は pane ごとにしか購読できないので，pane の顔ぶれが変わるたびに購読し直す
sub subscribe {
    my (@panes) = @_;
    unsubscribe();
    my $socket = connect_herdr() or return 0;
    my @subscriptions = (
        (map { { type => $_ } } qw(pane.agent_detected pane.exited pane.closed pane.moved workspace.renamed workspace.closed)),
        (map { { type => 'pane.agent_status_changed', pane_id => $_ } } @panes),
    );
    syswrite($socket, $json->encode({ id => 'omniwm-events', method => 'events.subscribe',
        params => { subscriptions => \@subscriptions } }) . "\n");
    ($events, $subscribed) = ($socket, join(' ', @panes));
    return 1;
}

my ($last, $lastError) = ('', '');
my ($server, $token);

sub report {
    my ($agents, $error) = @_;
    if (($error // '') ne $lastError) {
        $lastError = $error // '';
        send_frame('state', 'error', $error);
    }
    my $value = { agents => $agents, port => $server ? $server->sockport : undef, token => $token };
    my $text = $json->encode($value);
    return if $text eq $last;
    $last = $text;
    send_frame('event', 'agents', $value);
}

# 全体を取り直して送る。次に取り直すまでの秒数を返す
sub refresh {
    my ($result, $error) = request('session.snapshot');
    if (!$result) {
        unsubscribe();
        # 動いていないだけならエラー扱いにしない
        report(undef, $error eq 'herdr is not running' ? undef : $error);
        return $RETRY;
    }
    my $snapshot = $result->{snapshot} || $result;
    my %label = map { $_->{workspace_id} => $_->{label} } @{ $snapshot->{workspaces} || [] };
    my @agents = map { {
        pane => $_->{pane_id},
        status => $_->{agent_status},
        title => $_->{terminal_title_stripped} // $_->{name} // $_->{agent} // '',
        workspace => $label{ $_->{workspace_id} } // '',
        focused => $_->{focused} ? JSON::PP::true : JSON::PP::false,
    } } @{ $snapshot->{agents} || [] };
    report(\@agents, undef);
    my $panes = join(' ', sort map { $_->{pane} } @agents);
    if (!$events || $panes ne $subscribed) {
        # 取得と購読の間の変化を落とさないよう，購読し直したらもう一度取る
        return subscribe(split / /, $panes) ? $DEBOUNCE : $RETRY;
    }
    return $POLL;
}

# omniwmctl を動かして出力を返す。stdin は OmniWM との通信路なので読ませない
sub omniwm {
    my (@arguments) = @_;
    return undef unless $omniwmctl;
    my $pid = open(my $fh, '-|') // return undef;
    if (!$pid) {
        open(STDIN, '<', '/dev/null');
        exec($omniwmctl, @arguments) or POSIX::_exit(127);
    }
    my $output = do { local $/; <$fh> };
    close($fh);
    return $? ? undef : $output;
}

# herdr は Ghostty のタイトルを「ホスト名: workspace 名」にする。それで見分け，無ければ最初の Ghostty にする
sub ghostty_window {
    my $reply = eval { decode_json(omniwm('query', 'windows', '--bundle-id', 'com.mitchellh.ghostty', '--json') // '') };
    my @windows = @{ ref $reply eq 'HASH' && $reply->{result}{payload}{windows} || [] };
    my ($window) = ((grep { ($_->{title} // '') =~ /^\Q$host\E: / } @windows), @windows);
    return $window && $window->{id};
}

sub focus {
    my ($pane) = @_;
    my $window = ghostty_window();
    my (undef, $error) = request('agent.focus', { target => $pane });
    return $error if $error;
    return 'no Ghostty window' unless $window;
    return defined omniwm('window', 'navigate', $window) ? undef : 'could not focus the Ghostty window';
}

# 表示役（herdr ウィジェット）からの依頼を受ける口。provider に stdin で操作を送れるのは component だけで，
# ポップアウトを持てるウィジェットからは送れないので，127.0.0.1 の空きポートで HTTP を待ち受ける。
# ポートと起動ごとの合言葉は agents イベントに載せて渡す
$server = IO::Socket::INET->new(Listen => 5, LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp');
$token = do {
    open(my $fh, '<:raw', '/dev/urandom') or die "cannot open /dev/urandom: $!";
    read($fh, my $bytes, 16) == 16 or die 'cannot read /dev/urandom';
    unpack('H*', $bytes);
};

sub respond {
    my ($client, $status, $body) = @_;
    utf8::encode($body);  # herdr のエラー文に日本語が入りうる
    syswrite($client, "HTTP/1.1 $status\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: "
        . length($body) . "\r\nConnection: close\r\n\r\n$body");
    close($client);
}

# POST /focus，ヘッダ X-Herdr-Token に合言葉，本文に pane の ID
sub serve {
    my $client = $server->accept or return;
    my $select = IO::Select->new($client);
    my ($data, $deadline) = ('', time + 1);
    my ($head, $body, $length);
    while (1) {
        if (!defined $head && $data =~ /\A(.*?)\r\n\r\n/s) {
            $head = $1;
            ($length) = $head =~ /^Content-Length:\s*(\d+)\s*$/mi;
            $length //= 0;
        }
        if (defined $head && length($data) >= length($head) + 4 + $length) {
            $body = substr($data, length($head) + 4, $length);
            last;
        }
        my $left = $deadline - time;
        return close($client) if $left <= 0 || length($data) > 8192 || !$select->can_read($left);
        sysread($client, $data, 8192, length $data) or return close($client);
    }
    my ($given) = $head =~ /^X-Herdr-Token:\s*(\S+)\s*$/mi;
    return respond($client, '403 Forbidden', 'wrong token') unless ($given // '') eq $token;
    return respond($client, '404 Not Found', 'unknown request') unless $head =~ m{\APOST /focus HTTP/};
    return respond($client, '400 Bad Request', 'bad pane id') unless $body =~ /\A[\w:.-]{1,64}\z/;
    my $error = focus($body);
    respond($client, defined $error ? '500 Internal Server Error' : '200 OK', $error // 'ok');
}

my $next = 0;
while (1) {
    my $wait = $next - time;
    if ($wait <= 0) {
        $next = time + refresh();
        next;
    }
    my $select = IO::Select->new(\*STDIN);
    $select->add($events) if $events;
    $select->add($server) if $server;
    for my $ready ($select->can_read($wait)) {
        if ($events && $ready == $events) {
            if (!sysread($events, $eventBuffer, 65536, length $eventBuffer)) {
                unsubscribe();
                $next = time + $DEBOUNCE;
                next;
            }
            while ($eventBuffer =~ s/\A([^\n]*)\n//) {
                my $message = eval { decode_json($1) };
                next unless ref $message eq 'HASH';
                if ($message->{error}) {
                    # pane が消えた直後など。少し待って取り直す
                    unsubscribe();
                    $next = time + 1;
                    last;
                }
                next if $message->{result};
                my $soon = time + $DEBOUNCE;
                $next = $soon if $soon < $next;
            }
        } elsif ($server && $ready == $server) {
            serve();
        } else {
            # OmniWM から送る操作は無いので，閉じたことだけを見る
            exit 0 unless sysread(STDIN, my $ignored, 65536);
        }
    }
}
