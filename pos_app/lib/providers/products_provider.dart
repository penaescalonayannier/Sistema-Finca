import 'package:flutter/foundation.dart';
import '../models/models.dart';
import '../database/database_service.dart';

class ProductsProvider extends ChangeNotifier {
  final _db = DatabaseService();

  List<Product> _products = [];
  List<Product> _filteredProducts = [];
  String _searchQuery = '';
  bool _isLoading = false;
  String? _error;

  List<Product> get products =>
      _searchQuery.isEmpty ? _products : _filteredProducts;
  String get searchQuery => _searchQuery;
  bool get isLoading => _isLoading;
  String? get error => _error;
  bool get isEmpty => _products.isEmpty;

  /// The whole local catalog, ignoring the current search.
  List<Product> get allProducts => List.unmodifiable(_products);

  Future<void> loadProducts() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      _products = await _db.getProducts();
      _applySearch();
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void search(String query) {
    _searchQuery = query;
    _applySearch();
    notifyListeners();
  }

  void _applySearch() {
    if (_searchQuery.isEmpty) {
      _filteredProducts = _products;
    } else {
      final queryLower = _searchQuery.toLowerCase();
      _filteredProducts = _products.where((p) {
        return p.name.toLowerCase().contains(queryLower) ||
            p.code.toLowerCase().contains(queryLower);
      }).toList();
    }
  }

  void clearSearch() {
    _searchQuery = '';
    _filteredProducts = _products;
    notifyListeners();
  }

  Product? getProductById(String id) {
    try {
      return _products.firstWhere((p) => p.id == id);
    } catch (e) {
      return null;
    }
  }

  Future<void> refreshStock() async {
    await loadProducts();
  }
}
