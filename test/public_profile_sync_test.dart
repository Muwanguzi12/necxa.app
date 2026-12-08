import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/app_state.dart';
import 'package:necxa_flutter/data.dart';
import 'package:necxa_flutter/screens/public_profile_screen.dart';

void main() {
  testWidgets(
    'PublicProfileHeader renders bio once below followers/likes/posts container with real stats',
    (tester) async {
      final state = AppState();
      const customBio = 'Creator & music producer in Kampala.';
      final profile = Profile(
        id: 'user-123',
        username: 'samson_k',
        fullName: 'Samson K',
        bio: customBio,
        verified: true,
        aiVerified: false,
        createdAt: DateTime(2025, 1, 1),
        followersCount: 42,
        followingCount: 10,
        likesCount: 185,
        postsCount: 7,
        trustScore: 85,
        trustScoreTier: 'verified',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 400,
                child: PublicProfileHeader(
                  profile: profile,
                  state: state,
                  isFollowing: false,
                  isFriend: false,
                  isMe: false,
                  effectiveFollowers: profile.followersCount,
                  onBack: () {},
                  onOptions: () {},
                  onFollow: () {},
                  onMessage: () {},
                  onGift: () {},
                  onEdit: () {},
                ),
              ),
            ),
          ),
        ),
      );

      // Biography appears exactly once (not duplicated above action buttons).
      expect(find.text(customBio), findsOneWidget);

      // Stats row shows real followers, likes, and posts.
      expect(find.text('FOLLOWERS'), findsOneWidget);
      expect(find.text('42'), findsOneWidget);
      expect(find.text('LIKES'), findsOneWidget);
      expect(find.text('185'), findsOneWidget);
      expect(find.text('POSTS'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);

      // Biography is positioned below the FOLLOWERS / LIKES / POSTS container.
      final statsTop = tester.getTopLeft(find.text('FOLLOWERS')).dy;
      final bioTop = tester.getTopLeft(find.text(customBio)).dy;
      expect(bioTop, greaterThan(statsTop));
    },
  );

  testWidgets(
    'PublicProfileHeader shows fallback bio once and syncs live bio from myProfile when isMe',
    (tester) async {
      final state = AppState();
      final profile = Profile(
        id: 'me-1',
        username: 'me_user',
        fullName: 'Me User',
        bio: '',
        verified: false,
        aiVerified: false,
        createdAt: DateTime(2025, 1, 1),
        followersCount: 5,
        likesCount: 12,
        postsCount: 3,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 400,
                child: PublicProfileHeader(
                  profile: profile,
                  state: state,
                  isFollowing: false,
                  isFriend: false,
                  isMe: true,
                  effectiveFollowers: profile.followersCount,
                  onBack: () {},
                  onOptions: () {},
                  onFollow: () {},
                  onMessage: () {},
                  onGift: () {},
                  onEdit: () {},
                ),
              ),
            ),
          ),
        ),
      );

      const fallbackBio =
          'Welcome to my profile! Feel free to connect, message, and explore my listings and posts.';
      expect(find.text(fallbackBio), findsOneWidget);

      // Updating myProfile['bio'] syncs immediately for own profile.
      state.myProfile = {'id': 'me-1', 'bio': 'Updated synced bio'};
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 400,
                child: PublicProfileHeader(
                  profile: profile,
                  state: state,
                  isFollowing: false,
                  isFriend: false,
                  isMe: true,
                  effectiveFollowers: profile.followersCount,
                  onBack: () {},
                  onOptions: () {},
                  onFollow: () {},
                  onMessage: () {},
                  onGift: () {},
                  onEdit: () {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Updated synced bio'), findsOneWidget);
      expect(find.text(fallbackBio), findsNothing);
    },
  );

  test('Profile.fromMap preserves synced bio, followers, likes, and posts', () {
    final profile = Profile.fromMap({
      'id': 'u-9',
      'username': 'creator9',
      'full_name': 'Creator Nine',
      'bio': 'Verified creator bio',
      'followers_count': 19,
      'following_count': 4,
      'likes_count': 310,
      'posts_count': 11,
      'trust_score': 70,
    });

    expect(profile.bio, 'Verified creator bio');
    expect(profile.followersCount, 19);
    expect(profile.followingCount, 4);
    expect(profile.likesCount, 310);
    expect(profile.postsCount, 11);
  });
}
