import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:cached_network_image/cached_network_image.dart';

class ManageProfilesPage extends StatefulWidget {
  final FaselService service;
  final UserProfile? currentProfile;

  const ManageProfilesPage({
    super.key,
    required this.service,
    this.currentProfile,
  });

  @override
  State<ManageProfilesPage> createState() => _ManageProfilesPageState();
}

class _ManageProfilesPageState extends State<ManageProfilesPage> {
  List<UserProfile> _profiles = [];
  bool _isLoading = true;
  UserProfile? _editingProfile;

  // Edit form controllers
  final _nameController = TextEditingController();
  String _selectedMaturity = 'default';
  bool _autoplayEpisodes = true;
  String _selectedAvatarPath = '';

  // Available avatars (1-19)
  final List<String> _avatarPaths = List.generate(
    19,
    (i) => '/wp-content/themes/Faselplus/Assets/imgs/avatars/${i + 1}.png',
  );

  final List<Map<String, String>> _maturityOptions = [
    {'value': 'default', 'label': 'جميع الأعمار'},
    {'value': 'kids', 'label': 'للأطفال'},
    {'value': 'teen', 'label': 'للمراهقين'},
    {'value': 'adult', 'label': 'للكبار فقط'},
  ];

  @override
  void initState() {
    super.initState();
    _loadProfiles();
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _loadProfiles() async {
    setState(() => _isLoading = true);
    final profiles = await widget.service.fetchProfiles();
    if (mounted) {
      setState(() {
        _profiles = profiles;
        _isLoading = false;
      });
    }
  }

  void _startEditing(UserProfile profile) {
    // Extract avatar path from full URL
    String avatarPath = profile.avatarUrl;
    if (avatarPath.contains('/wp-content/')) {
      avatarPath = avatarPath.substring(avatarPath.indexOf('/wp-content/'));
    } else if (!avatarPath.startsWith('/')) {
      avatarPath = _avatarPaths[0]; // Default
    }

    setState(() {
      _editingProfile = profile;
      _nameController.text = profile.name;
      _selectedAvatarPath = avatarPath;
      _selectedMaturity = 'default';
      _autoplayEpisodes = true;
    });
  }

  void _cancelEditing() {
    setState(() {
      _editingProfile = null;
      _nameController.clear();
    });
  }

  void _showMaturityPicker() {
    showCupertinoModalPopup(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('إعدادات النضج العمري'),
        actions: _maturityOptions.map((option) {
          final isSelected = option['value'] == _selectedMaturity;
          return CupertinoActionSheetAction(
            onPressed: () {
              setState(() => _selectedMaturity = option['value']!);
              Navigator.pop(ctx);
            },
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (isSelected)
                  const Icon(
                    CupertinoIcons.checkmark,
                    color: CupertinoColors.white,
                    size: 20,
                  ),
                if (isSelected) const SizedBox(width: 8),
                Text(
                  option['label']!,
                  style: TextStyle(
                    color: CupertinoColors.white,
                    fontWeight: isSelected
                        ? FontWeight.bold
                        : FontWeight.normal,
                  ),
                ),
              ],
            ),
          );
        }).toList(),
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('إلغاء'),
        ),
      ),
    );
  }

  void _showAvatarSelection() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: Container(
          height: MediaQuery.of(context).size.height * 0.75,
          margin: const EdgeInsets.all(16),
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C1E),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                const SizedBox(height: 12),
                Container(
                  width: 40,
                  height: 5,
                  decoration: BoxDecoration(
                    color: Colors.white30,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'اختر صورة الملف الشخصي',
                  style: TextStyle(
                    color: AppColors.onSurface,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.5,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const SizedBox(height: 20),
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          crossAxisSpacing: 14,
                          mainAxisSpacing: 14,
                          childAspectRatio: 1,
                        ),
                    itemCount: _avatarPaths.length,
                    itemBuilder: (context, index) {
                      final avatarPath = _avatarPaths[index];
                      final isSelected = avatarPath == _selectedAvatarPath;
                      return GestureDetector(
                        onTap: () {
                          setState(() => _selectedAvatarPath = avatarPath);
                          Navigator.pop(context);
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isSelected
                                  ? Colors.white
                                  : Colors.transparent,
                              width: 3,
                            ),
                            boxShadow: isSelected
                                ? [
                                    BoxShadow(
                                      color: Colors.white.withValues(
                                        alpha: 0.25,
                                      ),
                                      blurRadius: 12,
                                      spreadRadius: 2,
                                    ),
                                  ]
                                : null,
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(13),
                            child: AppCachedImage(
                              imageUrl: '${BaseService.baseUrl}$avatarPath',
                              fit: BoxFit.cover,
                              alignment: Alignment.topCenter,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _saveProfile() async {
    if (_editingProfile == null) return;

    // Show loading
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const Center(child: AppLoader()),
    );

    // Call API
    bool success = await widget.service.updateProfile(
      uuid: _editingProfile!.uuid,
      name: _nameController.text,
      avatarPath: _selectedAvatarPath,
      restrictions: _selectedMaturity,
      autoplay: _autoplayEpisodes,
    );

    if (mounted) {
      Navigator.pop(context); // Close loading

      if (success) {
        // Check if we edited the current profile
        final isCurrentProfile =
            widget.currentProfile?.uuid == _editingProfile!.uuid;

        // Create updated profile
        final updatedProfile = UserProfile(
          uuid: _editingProfile!.uuid,
          name: _nameController.text,
          avatarUrl: '${BaseService.baseUrl}$_selectedAvatarPath',
        );

        setState(() => _editingProfile = null);

        TopNotification.show(
          context,
          message: 'تم حفظ التغييرات بنجاح',
          type: NotificationType.success,
        );

        _loadProfiles();

        // If we edited the current profile, pop with the updated profile
        if (isCurrentProfile && mounted) {
          Navigator.pop(context, updatedProfile);
        }
      } else {
        TopNotification.show(
          context,
          message: 'فشل حفظ التغييرات',
          type: NotificationType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          elevation: 0,
          automaticallyImplyLeading: false,
          leading: const AppBackButton(),
          title: const Text(
            'إدارة الملفات الشخصية',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 20,
              fontFamily: 'ThmanyahSans',
            ),
          ),
          centerTitle: true,
        ),
        body: _isLoading
            ? const Center(child: AppLoader())
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: _editingProfile != null
                      ? _buildEditForm()
                      : _buildProfilesList(),
                ),
              ),
      ),
    );
  }

  Widget _buildProfilesList() {
    return ListView.builder(
      padding: const EdgeInsets.only(left: 24, right: 24, top: 20, bottom: 80),
      itemCount: _profiles.length,
      itemBuilder: (context, index) {
        final profile = _profiles[index];

        return GestureDetector(
          onTap: () => _startEditing(profile),
          child: Container(
            margin: const EdgeInsets.only(bottom: AppSizes.paddingMedium),
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF1C1C1E),
                borderRadius: BorderRadius.circular(12),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSizes.paddingLarge,
                vertical: AppSizes.paddingMedium,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // ---- Avatar ----
                  Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.white24, width: 3),
                      image: DecorationImage(
                        image: CachedNetworkImageProvider(profile.avatarUrl),
                        fit: BoxFit.cover,
                        alignment: Alignment.topCenter,
                      ),
                    ),
                  ),

                  const SizedBox(width: 18),

                  // ---- Name + Subtitle ----
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          profile.name,
                          style: TextStyle(
                            color: AppColors.onSurface,
                            fontSize: AppSizes.h3, // Unified Heading
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'اضغط للتعديل',
                          style: TextStyle(color: Colors.white38, fontSize: 13),
                        ),
                      ],
                    ),
                  ),

                  // ---- Edit Arrow ----
                  const Icon(
                    CupertinoIcons
                        .chevron_left, // Points to the left in RTL to indicate entry
                    color: Colors.white24,
                    size: 20,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildEditForm() {
    return SingleChildScrollView(
      padding: const EdgeInsets.only(left: 32, right: 32, top: 20, bottom: 80),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Profile Avatar (Clickable)
          Center(
            child: GestureDetector(
              onTap: _showAvatarSelection,
              child: Stack(
                children: [
                  Container(
                    width: 100,
                    height: 100,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: Colors.white24, width: 3),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.5),
                          blurRadius: 16,
                          offset: const Offset(0, 8),
                        ),
                      ],
                      image: DecorationImage(
                        image: CachedNetworkImageProvider(
                          '${BaseService.baseUrl}$_selectedAvatarPath',
                        ),
                        fit: BoxFit.cover,
                        alignment: Alignment.topCenter,
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 0,
                    right: 0,
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.black, width: 2),
                      ),
                      child: const Icon(
                        CupertinoIcons.camera,
                        color: Colors.black,
                        size: 16,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Center(
            child: Text(
              'اضغط لتغيير الصورة',
              style: TextStyle(
                color: Colors.white38,
                fontSize: 12,
                fontFamily: 'ThmanyahSans',
              ),
            ),
          ),
          const SizedBox(height: 32),

          // Name Field
          const Text(
            'الاسم',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 14,
              fontFamily: 'ThmanyahSans',
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C1E),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(CupertinoIcons.person, color: Colors.white38),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _nameController,
                    textAlign: TextAlign.right,
                    textDirection: TextDirection.rtl,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontFamily: 'ThmanyahSans',
                    ),
                    decoration: const InputDecoration(
                      hintText: 'أدخل الاسم',
                      hintStyle: TextStyle(color: Colors.white38),
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(vertical: 16),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          // Maturity Settings
          const Text(
            'إعدادات النضج العمري',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 14,
              fontFamily: 'ThmanyahSans',
            ),
          ),
          const SizedBox(height: 8),
          GestureDetector(
            onTap: _showMaturityPicker,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              decoration: BoxDecoration(
                color: const Color(0xFF1C1C1E),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(
                    CupertinoIcons.person_badge_plus,
                    color: Colors.white38,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    _maturityOptions.firstWhere(
                      (o) => o['value'] == _selectedMaturity,
                      orElse: () => {'label': 'جميع الأعمار'},
                    )['label']!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontFamily: 'ThmanyahSans',
                    ),
                  ),
                  const Spacer(),
                  const Icon(
                    CupertinoIcons.chevron_down,
                    color: Colors.white38,
                    size: 18,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),

          // Autoplay Settings
          const Text(
            'إعدادات التشغيل التلقائي',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 14,
              fontFamily: 'ThmanyahSans',
            ),
          ),
          const SizedBox(height: 12),

          // Autoplay Switch Row
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C1E),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'العرض التلقائي للحلقات التالية',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                CupertinoSwitch(
                  value: _autoplayEpisodes,
                  activeTrackColor: const Color(0xFF34C759),
                  inactiveTrackColor: const Color(0xFF2C2C2E),
                  thumbColor: Colors.black,
                  onChanged: (value) =>
                      setState(() => _autoplayEpisodes = value),
                ),
              ],
            ),
          ),
          const SizedBox(height: 40),

          // Action Buttons
          Row(
            children: [
              // Cancel Button
              Expanded(
                child: Container(
                  height: 52,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1C1C1E),
                    borderRadius: BorderRadius.circular(AppSizes.radiusMedium),
                  ),
                  child: CupertinoButton(
                    padding: EdgeInsets.zero,
                    onPressed: _cancelEditing,
                    child: const Text(
                      'إلغاء',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 16,
                        fontFamily: 'ThmanyahSans',
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              // Save Button
              Expanded(
                flex: 2,
                child: Container(
                  height: 52,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF34C759), Color(0xFF30B350)],
                    ),
                    borderRadius: BorderRadius.circular(AppSizes.radiusMedium),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF34C759).withValues(alpha: 0.4),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: CupertinoButton(
                    padding: EdgeInsets.zero,
                    onPressed: _saveProfile,
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          CupertinoIcons.checkmark_circle,
                          color: Colors.white,
                        ),
                        SizedBox(width: 8),
                        Text(
                          'حفظ التغييرات',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
