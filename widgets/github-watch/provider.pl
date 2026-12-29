#!/usr/bin/perl
# github-watch の provider。OmniWM とは stdin / stdout の JSON Lines でやりとりする
# （https://omniwm.app/omnishell/reference/providers/）。
# 1 分ごとに gh で，自分の開いている PR と自分宛てのレビュー依頼を取り，
#   ["event", "prs", {"mine": [{"url", "repo", "number", "title", "draft", "age", "ci", "commit", "decision",
#                               "merge", "unresolved", "review": {"at", "author", "state"}}, ...],
#                     "reviews": [{"url", "repo", "number", "title", "age", "author", "bot"}, ...],
#                     "updated": "14:05"}]
#   ["state", "error", null]
# を送る（age は最後の更新からの日数）。stdin が閉じたら終わる。
# 追加のモジュールを入れなくて済むよう，macOS 標準の perl と JSON::PP だけで書いている。
use strict;
use warnings;
use JSON::PP;
use IO::Select;
use POSIX qw(strftime);
use Time::Local qw(timegm);

$| = 1;
my $json = JSON::PP->new->utf8->canonical->allow_nonref;
my $INTERVAL = 60;
my $TIMEOUT = 30;

# OmniWM から起動されると PATH に Nix のプロファイルが入っていないので，置き場所を直接探す
my $user = getpwuid($<);
$ENV{USER} = $user;
my ($gh) = grep { -x $_ } (
    "/etc/profiles/per-user/$user/bin/gh",
    "$ENV{HOME}/.nix-profile/bin/gh",
    map { "$_/gh" } split(/:/, $ENV{PATH} // ''),
);

my $QUERY = <<'GRAPHQL';
{
  viewer { login }
  mine: search(query: "is:pr is:open author:@me archived:false sort:updated-desc", type: ISSUE, first: 30) {
    nodes { ... on PullRequest {
      url number title isDraft updatedAt reviewDecision mergeStateStatus
      repository { name }
      reviews(last: 10) { nodes { state submittedAt author { login } } }
      reviewThreads(last: 50) { nodes { isResolved } }
      commits(last: 1) { nodes { commit { oid statusCheckRollup { state } } } }
    } }
  }
  reviews: search(query: "is:pr is:open user-review-requested:@me archived:false draft:false sort:updated-desc", type: ISSUE, first: 30) {
    nodes { ... on PullRequest {
      url number title updatedAt
      repository { name }
      author { __typename login }
    } }
  }
}
GRAPHQL

sub send_frame {
    print $json->encode([@_]), "\n";
}

sub age {
    my ($y, $mo, $d, $h, $mi, $s) = ($_[0] // '') =~ /^(\d+)-(\d+)-(\d+)T(\d+):(\d+):(\d+)Z$/ or return 0;
    return int((time - timegm($s, $mi, $h, $d, $mo - 1, $y)) / 86400);
}

sub common {
    my ($pr) = @_;
    return (url => $pr->{url}, repo => $pr->{repository}{name}, number => $pr->{number},
        title => $pr->{title}, age => age($pr->{updatedAt}));
}

sub mine {
    my ($pr, $me) = @_;
    my $commit = ($pr->{commits}{nodes} || [])->[0]{commit} || {};
    # 自分の返信も review として並ぶので，ほかの人の最後のものを探す
    my ($review) = sort { $b->{submittedAt} cmp $a->{submittedAt} }
        grep { $_->{submittedAt} && ($_->{author}{login} // '') ne $me } @{ $pr->{reviews}{nodes} || [] };
    return {
        common($pr),
        draft => $pr->{isDraft},
        ci => ($commit->{statusCheckRollup} || {})->{state},
        commit => $commit->{oid},
        decision => $pr->{reviewDecision},
        merge => $pr->{mergeStateStatus},
        unresolved => scalar(grep { !$_->{isResolved} } @{ $pr->{reviewThreads}{nodes} || [] }),
        review => $review && { at => $review->{submittedAt}, state => $review->{state},
            author => $review->{author}{login} // 'ghost' },
    };
}

# PR の一覧を返す。失敗したら undef とエラー文を返す
sub fetch {
    return (undef, 'gh not found') unless $gh;
    my $pid = open(my $fh, '-|') // return (undef, "cannot fork: $!");
    if (!$pid) {
        # stdin は OmniWM との通信路なので，gh に読ませない
        open(STDIN, '<', '/dev/null');
        # 通信が固まっても次へ進めるよう，時間が来たら gh ごと止める
        alarm $TIMEOUT;
        exec($gh, 'api', 'graphql', '-f', "query=$QUERY") or POSIX::_exit(127);
    }
    my $output = do { local $/; <$fh> };
    close($fh);
    return (undef, 'gh timed out') if $? & 127;
    return (undef, "gh exited with status " . ($? >> 8)) if $?;
    my $data = (eval { decode_json($output) } || {})->{data};
    return (undef, 'unexpected gh output') unless ref $data eq 'HASH' && $data->{mine} && $data->{reviews};
    my $me = $data->{viewer}{login};
    return ({
        mine => [map { mine($_, $me) } grep { $_->{url} } @{ $data->{mine}{nodes} }],
        reviews => [map { +{ common($_), author => $_->{author}{login} // 'ghost',
            bot => ($_->{author}{__typename} // '') eq 'Bot' ? JSON::PP::true : JSON::PP::false } }
            grep { $_->{url} } @{ $data->{reviews}{nodes} }],
        updated => strftime('%H:%M', localtime),
    }, undef);
}

sub refresh {
    my ($prs, $error) = fetch();
    send_frame('event', 'prs', $prs) if $prs;
    # 失敗しても前回の値は残し，エラーだけ知らせる
    send_frame('state', 'error', $error);
}

my $stdin = IO::Select->new(\*STDIN);
my $next = 0;
while (1) {
    my $wait = $next - time;
    if ($wait <= 0) {
        refresh();
        $next = time + $INTERVAL;
        next;
    }
    next unless $stdin->can_read($wait);
    # 受け取るアクションは無いので，閉じたかどうかだけを見る
    last unless sysread(STDIN, my $chunk, 65536);
}
