import 'package:supabase_flutter/supabase_flutter.dart';
import 'finance_backend.dart';
import 'local_db_service.dart';
import '../utils/product_thumbnail.dart';

class CommerceDashboardData {
  const CommerceDashboardData({
    required this.activeListings,
    required this.lowStockListings,
    required this.totalOrders,
    required this.openOrders,
    required this.grossSalesUgx,
    required this.releasedEarningsUgx,
    required this.heldEarningsUgx,
    required this.ratingAverage,
    required this.ratingCount,
    required this.listings,
    required this.recentOrders,
    this.isDelta = false,
    this.syncCursor,
  });

  static bool isProductListing(Map<String, dynamic> listing) {
    // 1. Explicit property flags
    if (listing['is_property_listing'] == true ||
        listing['is_property'] == true ||
        listing['property_id'] != null) {
      return false;
    }

    // 2. Property specific metadata fields
    if (listing['property_type'] != null ||
        listing['bedrooms'] != null ||
        listing['bathrooms'] != null ||
        listing['sqft'] != null ||
        listing['amenities'] != null ||
        listing['price_period'] != null ||
        listing['gps_node_id'] != null) {
      return false;
    }

    // 3. Category inspection
    final cat = (listing['category'] ?? listing['listing_type'] ?? '')
        .toString()
        .trim()
        .toUpperCase();

    const propertyKeywords = {
      'APARTMENT',
      'HOUSE',
      'VILLA',
      'COMMERCIAL',
      'LAND',
      'RESIDENTIAL',
      'REAL_ESTATE',
      'PROPERTY',
      'RENTAL',
      'CONDO',
      'PLOT',
    };

    if (propertyKeywords.contains(cat) ||
        propertyKeywords.any((keyword) => cat.contains(keyword))) {
      return false;
    }

    return true;
  }

  factory CommerceDashboardData.fromJson(Map<String, dynamic> json) {
    final rawListings = _maps(json['listings']);
    final productListings = rawListings.where(isProductListing).toList();

    return CommerceDashboardData(
      activeListings: json.containsKey('activeListings')
          ? _integer(json['activeListings'])
          : productListings.where((l) => l['status'] == 'active').length,
      lowStockListings: json.containsKey('lowStockListings')
          ? _integer(json['lowStockListings'])
          : productListings.where((l) {
              final stock = (l['stock_count'] as num?)?.round() ?? 0;
              return stock <= 5;
            }).length,
      totalOrders: _integer(json['totalOrders']),
      openOrders: _integer(json['openOrders']),
      grossSalesUgx: _integer(json['grossSalesUgx']),
      releasedEarningsUgx: _integer(json['releasedEarningsUgx']),
      heldEarningsUgx: _integer(json['heldEarningsUgx']),
      ratingAverage: _number(json['ratingAverage']),
      ratingCount: _integer(json['ratingCount']),
      listings: productListings,
      recentOrders: _maps(
        json['recentOrders'],
      ).map(CommerceOrder.fromJson).toList(),
      isDelta: json['isDelta'] == true,
      syncCursor: json['syncCursor']?.toString(),
    );
  }

  final int activeListings;
  final int lowStockListings;
  final int totalOrders;
  final int openOrders;
  final int grossSalesUgx;
  final int releasedEarningsUgx;
  final int heldEarningsUgx;
  final double ratingAverage;
  final int ratingCount;
  final List<Map<String, dynamic>> listings;
  final List<CommerceOrder> recentOrders;
  final bool isDelta;
  final String? syncCursor;

  CommerceDashboardData mergeDelta(CommerceDashboardData update) {
    if (!update.isDelta) return update;
    final listingsById = <String, Map<String, dynamic>>{
      for (final listing in listings)
        if (listing['id'] != null && isProductListing(listing))
          listing['id'].toString(): listing,
    };
    for (final listing in update.listings) {
      final id = listing['id']?.toString();
      if (id != null && id.isNotEmpty && isProductListing(listing)) {
        listingsById[id] = listing;
      }
    }
    final mergedListings = listingsById.values.toList();
    final ordersById = {for (final order in recentOrders) order.id: order};
    for (final order in update.recentOrders) {
      ordersById[order.id] = order;
    }
    final mergedOrders = ordersById.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return CommerceDashboardData(
      // Compact deltas carry authoritative aggregate metrics separately
      // from the partial listing records. Recomputing from those records can
      // incorrectly reset dashboard counts when status/stock fields are absent.
      activeListings: update.activeListings,
      lowStockListings: update.lowStockListings,
      totalOrders: update.totalOrders,
      openOrders: update.openOrders,
      grossSalesUgx: update.grossSalesUgx,
      releasedEarningsUgx: update.releasedEarningsUgx,
      heldEarningsUgx: update.heldEarningsUgx,
      ratingAverage: update.ratingAverage,
      ratingCount: update.ratingCount,
      listings: mergedListings,
      recentOrders: mergedOrders.take(10).toList(),
      syncCursor: update.syncCursor,
    );
  }

  Map<String, dynamic> toJson() => {
    'activeListings': activeListings,
    'lowStockListings': lowStockListings,
    'totalOrders': totalOrders,
    'openOrders': openOrders,
    'grossSalesUgx': grossSalesUgx,
    'releasedEarningsUgx': releasedEarningsUgx,
    'heldEarningsUgx': heldEarningsUgx,
    'ratingAverage': ratingAverage,
    'ratingCount': ratingCount,
    'listings': listings,
    'recentOrders': recentOrders.map((order) => order.toJson()).toList(),
    'isDelta': false,
    if (syncCursor != null) 'syncCursor': syncCursor,
  };
}

class CommerceOrder {
  const CommerceOrder({
    required this.id,
    required this.orderNumber,
    required this.buyerId,
    required this.sellerId,
    required this.listingId,
    required this.productTitle,
    required this.productMediaUrl,
    this.productThumbnail,
    required this.quantity,
    required this.unitPriceUgx,
    required this.deliveryFeeUgx,
    required this.totalUgx,
    required this.status,
    required this.paymentStatus,
    required this.settlementStatus,
    required this.deliveryAddress,
    required this.createdAt,
    required this.delivery,
    required this.buyer,
    required this.seller,
    required this.driver,
    required this.settlements,
    this.pickupCode,
    this.deliveryCode,
    this.updatedAt,
  });

  factory CommerceOrder.fromJson(Map<String, dynamic> json) {
    final metadata = _map(json['metadata']) ?? const {};
    final rawMediaUrl =
        json['product_media_url']?.toString() ??
        metadata['product_media_url']?.toString();
    final resolvedThumb =
        resolveProductThumbnailUrl(json, fallbackMediaUrl: rawMediaUrl) ??
        resolveProductThumbnailUrl(metadata, fallbackMediaUrl: rawMediaUrl);

    return CommerceOrder(
      id: json['id']?.toString() ?? '',
      orderNumber: json['order_number']?.toString() ?? 'Order',
      buyerId: json['buyer_id']?.toString() ?? '',
      sellerId: json['seller_id']?.toString() ?? '',
      listingId: json['listing_id']?.toString() ?? '',
      productTitle: json['product_title']?.toString() ?? 'Product',
      productMediaUrl: rawMediaUrl ?? resolvedThumb,
      productThumbnail: resolvedThumb,
      quantity: _integer(json['quantity']),
      unitPriceUgx: _integer(json['unit_price_ugx']),
      deliveryFeeUgx: _integer(json['delivery_fee_ugx']),
      totalUgx: _integer(json['total_ugx']),
      status: json['status']?.toString() ?? 'pending',
      paymentStatus: json['payment_status']?.toString() ?? 'PENDING',
      settlementStatus: json['settlement_status']?.toString() ?? 'pending',
      deliveryAddress: json['delivery_address']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
      delivery: _map(json['delivery']),
      buyer: _map(json['buyer']),
      seller: _map(json['seller']),
      driver: _map(json['driver']),
      settlements: _maps(json['settlements']),
      pickupCode: json['pickupCode']?.toString(),
      deliveryCode: json['deliveryCode']?.toString(),
      updatedAt: DateTime.tryParse(json['updated_at']?.toString() ?? ''),
    );
  }

  final String id;
  final String orderNumber;
  final String buyerId;
  final String sellerId;
  final String listingId;
  final String productTitle;
  final String? productMediaUrl;
  final String? productThumbnail;
  final int quantity;
  final int unitPriceUgx;
  final int deliveryFeeUgx;
  final int totalUgx;
  final String status;
  final String paymentStatus;
  final String settlementStatus;
  final String deliveryAddress;
  final DateTime createdAt;
  final Map<String, dynamic>? delivery;
  final Map<String, dynamic>? buyer;
  final Map<String, dynamic>? seller;
  final Map<String, dynamic>? driver;
  final List<Map<String, dynamic>> settlements;
  final String? pickupCode;
  final String? deliveryCode;
  final DateTime? updatedAt;

  String? get resolvedThumbnailUrl => resolveProductThumbnailUrl({
    'product_thumbnail': productThumbnail,
    'product_media_url': productMediaUrl,
  });

  CommerceOrder copyWithThumbnail(String? thumbnailUrl) {
    if (thumbnailUrl == null || thumbnailUrl.isEmpty) return this;
    return CommerceOrder(
      id: id,
      orderNumber: orderNumber,
      buyerId: buyerId,
      sellerId: sellerId,
      listingId: listingId,
      productTitle: productTitle,
      productMediaUrl:
          (productMediaUrl == null || isVideoMediaUrl(productMediaUrl))
          ? thumbnailUrl
          : productMediaUrl,
      productThumbnail: thumbnailUrl,
      quantity: quantity,
      unitPriceUgx: unitPriceUgx,
      deliveryFeeUgx: deliveryFeeUgx,
      totalUgx: totalUgx,
      status: status,
      paymentStatus: paymentStatus,
      settlementStatus: settlementStatus,
      deliveryAddress: deliveryAddress,
      createdAt: createdAt,
      delivery: delivery,
      buyer: buyer,
      seller: seller,
      driver: driver,
      settlements: settlements,
      pickupCode: pickupCode,
      deliveryCode: deliveryCode,
      updatedAt: updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'order_number': orderNumber,
    'buyer_id': buyerId,
    'seller_id': sellerId,
    'listing_id': listingId,
    'product_title': productTitle,
    'product_media_url': productMediaUrl,
    if (productThumbnail != null) 'product_thumbnail': productThumbnail,
    'quantity': quantity,
    'unit_price_ugx': unitPriceUgx,
    'delivery_fee_ugx': deliveryFeeUgx,
    'total_ugx': totalUgx,
    'status': status,
    'payment_status': paymentStatus,
    'settlement_status': settlementStatus,
    'delivery_address': deliveryAddress,
    'created_at': createdAt.toUtc().toIso8601String(),
    if (updatedAt != null) 'updated_at': updatedAt!.toUtc().toIso8601String(),
    'delivery': _cacheDelivery(delivery),
    'buyer': _cacheProfile(buyer),
    'seller': _cacheProfile(seller),
    'driver': _cacheProfile(driver),
    'settlements': settlements,
  };

  String participantName(String role) {
    final profile = switch (role) {
      'buyer' => buyer,
      'seller' => seller,
      'driver' => driver,
      _ => null,
    };
    return profile?['full_name']?.toString().trim().isNotEmpty == true
        ? profile!['full_name'].toString()
        : profile?['username']?.toString() ?? role;
  }
}

class CommerceOrderPage {
  const CommerceOrderPage({
    required this.orders,
    this.nextCursor,
    this.syncCursor,
  });

  final List<CommerceOrder> orders;
  final String? nextCursor;
  final String? syncCursor;
}

class CommerceService {
  CommerceService({FinanceBackend? backend})
    : _backend = backend ?? FinanceBackend.instance;

  final FinanceBackend _backend;

  Future<CommerceDashboardData> fetchVendorDashboard({
    String? updatedSince,
  }) async {
    final response = await _backend.invoke(
      'commerce_dashboard',
      body: {if (updatedSince != null) 'updatedSince': updatedSince},
    );
    final dashboard = _map(response['dashboard']) ?? {};
    dashboard['isDelta'] = response['isDelta'] == true;
    dashboard['syncCursor'] = response['syncCursor'];
    return CommerceDashboardData.fromJson(dashboard);
  }

  Future<CommerceOrderPage> fetchOrders({
    String role = 'buyer',
    String? cursor,
    String? updatedSince,
    int limit = 20,
  }) async {
    final response = await _backend.invoke(
      'list_commerce_orders',
      body: {
        'role': role,
        'cursor': cursor,
        if (updatedSince != null) 'updatedSince': updatedSince,
        'limit': limit,
      },
    );
    return CommerceOrderPage(
      orders: _maps(response['orders']).map(CommerceOrder.fromJson).toList(),
      nextCursor: response['nextCursor']?.toString(),
      syncCursor: response['syncCursor']?.toString(),
    );
  }

  Future<CommerceOrder> fetchOrder(
    String orderId, {
    int eventCursor = 0,
  }) async {
    final response = await _backend.invoke(
      'get_commerce_order',
      body: {'orderId': orderId, 'eventCursor': eventCursor},
    );
    return CommerceOrder.fromJson(_map(response['order']) ?? {});
  }

  Future<List<CommerceOrder>> fetchAvailableDeliveries() async {
    final response = await _backend.invoke('list_available_deliveries');
    return _maps(response['deliveries']).map(CommerceOrder.fromJson).toList();
  }

  Future<void> transitionOrder(
    String orderId,
    String transition, {
    String? verificationCode,
    Map<String, dynamic> metadata = const {},
  }) async {
    await _backend.invoke(
      'transition_commerce_order',
      body: {
        'orderId': orderId,
        'transition': transition,
        if (verificationCode != null) 'verificationCode': verificationCode,
        'metadata': metadata,
      },
    );
  }

  Future<Map<String, dynamic>> updateInventory({
    required String listingId,
    required int stockCount,
    String? status,
  }) async {
    final response = await _backend.invoke(
      'update_commerce_inventory',
      body: {
        'listingId': listingId,
        'stockCount': stockCount,
        if (status != null) 'status': status,
      },
    );
    return _map(response['listing']) ?? {};
  }

  Future<Map<String, dynamic>> reviewEligibility(String listingId) =>
      _backend.invoke('review_eligibility', body: {'listingId': listingId});

  Future<Map<String, dynamic>> submitReview({
    required String orderId,
    required int rating,
    required String comment,
    List<String> mediaUrls = const [],
  }) => _backend.invoke(
    'submit_commerce_review',
    body: {
      'orderId': orderId,
      'rating': rating,
      'comment': comment,
      'mediaUrls': mediaUrls,
    },
  );

  Future<Map<String, dynamic>> fetchReviews({
    required String listingId,
    String? cursor,
    int limit = 20,
  }) => _backend.invoke(
    'list_commerce_reviews',
    body: {'listingId': listingId, 'cursor': cursor, 'limit': limit},
  );

  Future<Map<String, dynamic>> respondToReview({
    required String reviewId,
    required String response,
  }) => _backend.invoke(
    'respond_to_commerce_review',
    body: {'reviewId': reviewId, 'response': response},
  );

  Future<Map<String, dynamic>> fetchVendorReviews({
    String? cursor,
    String? updatedSince,
    int limit = 20,
  }) => _backend.invoke(
    'list_vendor_reviews',
    body: {
      'cursor': cursor,
      if (updatedSince != null) 'updatedSince': updatedSince,
      'limit': limit,
    },
  );

  /// Permanently deletes a product listing owned by the current vendor.
  Future<void> deleteListing(String listingId) => _backend.invoke(
    'delete_commerce_listing',
    body: {'listingId': listingId},
  );

  /// Creates a new physical or digital product listing for this vendor.
  Future<Map<String, dynamic>> addProduct({
    required String title,
    required int priceUgx,
    required int stockCount,
    String? sku,
    String? category,
    String? description,
    String? mediaUrl,
  }) async {
    final response = await _backend.invoke(
      'add_commerce_listing',
      body: {
        'title': title,
        'priceUgx': priceUgx,
        'stockCount': stockCount,
        if (sku != null && sku.isNotEmpty) 'sku': sku,
        if (category != null && category.isNotEmpty) 'category': category,
        if (description != null && description.isNotEmpty)
          'description': description,
        if (mediaUrl != null && mediaUrl.isNotEmpty) 'mediaUrl': mediaUrl,
      },
    );
    return _map(response['listing']) ?? {};
  }

  /// Bulk updates multiple listings' stock counts in a single batch.
  Future<List<dynamic>> bulkUpdateInventory(Map<String, int> updates) async {
    final response = await _backend.invoke(
      'bulk_update_inventory',
      body: {
        'updates': updates.entries
            .map((e) => {'listingId': e.key, 'stockCount': e.value})
            .toList(),
      },
    );
    return response['results'] as List<dynamic>? ?? const [];
  }

  /// Retrieves recent stock adjustments and history for the vendor's products.
  Future<List<Map<String, dynamic>>> fetchStockHistory({
    String? listingId,
  }) async {
    final response = await _backend.invoke(
      'stock_history',
      body: {if (listingId != null) 'listingId': listingId},
    );
    return _maps(response['events']);
  }

  static final Map<String, String> _thumbnailCache = {};

  /// Resolves Shop image thumbnails for [listingIds], consulting inline Shop
  /// records, the local SQLite Shop cache, and SP1 Supabase `listings`.
  Future<Map<String, String>> resolveThumbnailsByListingIds(
    Iterable<String> listingIds, {
    List<Map<String, dynamic>> inlineListings = const [],
  }) async {
    final resolved = <String, String>{};
    final targetIds = listingIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    if (targetIds.isEmpty) return resolved;

    for (final listing in inlineListings) {
      final id = listing['id']?.toString().trim() ?? '';
      if (id.isEmpty) continue;
      final thumb = resolveProductThumbnailUrl(listing);
      if (thumb != null) {
        _thumbnailCache[id] = thumb;
        if (targetIds.contains(id)) resolved[id] = thumb;
      }
    }

    for (final id in targetIds) {
      final cached = _thumbnailCache[id];
      if (cached != null) resolved[id] = cached;
    }

    var missing = targetIds.difference(resolved.keys.toSet());
    if (missing.isEmpty) return resolved;

    try {
      final localListings = await LocalDbService().getCachedListings(limit: 300);
      for (final listing in localListings) {
        final id = listing['id']?.toString().trim() ?? '';
        if (id.isEmpty) continue;
        final thumb = resolveProductThumbnailUrl(listing);
        if (thumb != null) {
          _thumbnailCache[id] = thumb;
          if (targetIds.contains(id)) resolved[id] = thumb;
        }
      }
    } catch (_) {}

    missing = targetIds.difference(resolved.keys.toSet());
    if (missing.isEmpty) return resolved;

    try {
      final rows = await Supabase.instance.client
          .from('listings')
          .select('id, thumbnail_url, image_url, media_url, photos')
          .inFilter('id', missing.toList());
      for (final raw in List<dynamic>.from(rows as List)) {
        final listing = _map(raw);
        if (listing == null) continue;
        final id = listing['id']?.toString().trim() ?? '';
        if (id.isEmpty) continue;
        final thumb = resolveProductThumbnailUrl(listing);
        if (thumb != null) {
          _thumbnailCache[id] = thumb;
          resolved[id] = thumb;
        }
      }
    } catch (_) {}

    return resolved;
  }

  List<Map<String, dynamic>> applyThumbnailsToListings(
    List<Map<String, dynamic>> listings,
    Map<String, String> thumbnailsById,
  ) {
    return listings.map((listing) {
      final id = listing['id']?.toString().trim() ?? '';
      final thumb = thumbnailsById[id] ?? resolveProductThumbnailUrl(listing);
      if (thumb == null || thumb.isEmpty) return listing;
      return {
        ...listing,
        'thumbnail_url': thumb,
        'product_thumbnail': thumb,
      };
    }).toList();
  }

  List<CommerceOrder> applyThumbnailsToOrders(
    List<CommerceOrder> orders,
    Map<String, String> thumbnailsById,
  ) {
    return orders.map((order) {
      final thumb =
          thumbnailsById[order.listingId.trim()] ?? order.resolvedThumbnailUrl;
      return order.copyWithThumbnail(thumb);
    }).toList();
  }
}

int _integer(dynamic value) =>
    (value as num?)?.round() ?? int.tryParse(value?.toString() ?? '') ?? 0;

double _number(dynamic value) =>
    (value as num?)?.toDouble() ??
    double.tryParse(value?.toString() ?? '') ??
    0;

Map<String, dynamic>? _map(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

List<Map<String, dynamic>> _maps(dynamic value) {
  if (value is! List) return const [];
  return value.map(_map).whereType<Map<String, dynamic>>().toList();
}

Map<String, dynamic>? _cacheProfile(Map<String, dynamic>? profile) {
  if (profile == null) return null;
  return {
    for (final key in ['id', 'full_name', 'username', 'avatar_url'])
      if (profile[key] != null) key: profile[key],
  };
}

Map<String, dynamic>? _cacheDelivery(Map<String, dynamic>? delivery) {
  if (delivery == null) return null;
  return {
    for (final key in [
      'id',
      'order_id',
      'driver_id',
      'status',
      'delivery_fee_ugx',
      'delivery_method',
      'delivery_speed',
      'pickup_location',
      'dropoff_location',
      'dropoff_address',
      'pickup_ready_at',
      'assigned_at',
      'picked_up_at',
      'delivered_at',
      'completed_at',
      'proof',
      'updated_at',
    ])
      if (delivery[key] != null) key: delivery[key],
  };
}
