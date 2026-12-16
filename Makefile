TARGET := iphone:clang:latest:15.0
ARCHS := arm64

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME := MLSkinManager

MLSkinManager_FILES := \
	Sources/main.m \
	Sources/AppDelegate.m \
	Sources/ZipExtractor.m \
	Sources/FolderBridge.m \
	Sources/PackCatalogService.m \
	Sources/MainViewController.m

MLSkinManager_FRAMEWORKS := UIKit Foundation UniformTypeIdentifiers
MLSkinManager_LIBRARIES := z
MLSkinManager_CFLAGS := -fobjc-arc -Wall -Wextra

include $(THEOS_MAKE_PATH)/application.mk
